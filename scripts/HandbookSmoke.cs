using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Xml.Linq;
using ScintillaNET;

internal static class HandbookSmoke {
    const BindingFlags F = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    static object Get(object o, string name) { return o.GetType().GetField(name, F).GetValue(o); }
    static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }
    static void Capture(Form form, string dir, string file) {
        // DrawToBitmap cannot capture Scintilla's DirectWrite surface.
        var code = (Scintilla)Get(Get(form, "preview"), "Edit");
        code.Technology = Technology.Default;
        Application.DoEvents();
        using (var bitmap = new Bitmap(form.Width, form.Height)) {
            form.DrawToBitmap(bitmap, new Rectangle(Point.Empty, bitmap.Size));
            bitmap.Save(Path.Combine(dir, file + ".png"));
        }
        code.Technology = Technology.DirectWrite;
    }
    static Form Open(Form owner) {
        var button = ((ToolStrip)Get(owner, "tools")).Items["book-open"];
        Check(button != null && button.ToolTipText.Contains("自查手册"), "missing handbook button");
        button.PerformClick();
        var dialog = (Form)Get(owner, "handbook");
        dialog.Opacity = 0;
        Application.DoEvents();
        return dialog;
    }
    static void Install(Type type, byte[] bytes, CancellationToken token) {
        type.GetMethod("Install", BindingFlags.Static | BindingFlags.NonPublic).Invoke(null, new object[]{bytes, token});
    }
    [STAThread] static int Main(string[] args) {
        try {
            var run = args[0];
            var profile = Path.Combine(run, "profile");
            Environment.SetEnvironmentVariable("MINICPP_HOME", profile);
            string path = Path.Combine(profile, "handbook.xml");
            byte[] full = File.ReadAllBytes(args[1]);
            var source = XElement.Load(args[1]);
            int total = source.Descendants("Entry").Count();
            int basic = source.Elements("Group").Where(g => (bool?)g.Attribute("basic") == true).Elements("Entry").Count();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var assembly = Assembly.LoadFrom(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "MiniCpp.exe"));
            var type = assembly.GetType("MiniCpp.Handbook", true);
            using (var owner = (Form)Activator.CreateInstance(assembly.GetType("MiniCpp.MainForm"), new object[]{new string[0]})) {
                owner.Opacity = 0;
                owner.ShowInTaskbar = false;
                owner.Show();
                Application.DoEvents();
                using (var dialog = Open(owner)) {
                    Check(Open(owner) == dialog, "duplicate handbook windows");
                    var search = (TextBox)Get(dialog, "search");
                    var list = (ListBox)Get(dialog, "results");
                    var notice = (LinkLabel)Get(dialog, "update");
                    var code = (Scintilla)Get(Get(dialog, "preview"), "Edit");
                    Check(list.Items.Count == basic && notice.Text.Contains("立即更新") && notice.Links.Count == 1, "basic entries or notice");
                    Check(!File.Exists(path) && code.ReadOnly && code.Text.Contains("#include"), "unexpected local update or preview");
                    Capture(dialog, run, "handbook");
                    foreach (var query in new[]{"/include", "/io", "/var", "/if", "/switch", "/for", "/while", "/do-while", "/array", "/struct", "/solve", "/main", "/fremain", "/template"}) {
                        search.Text = query;
                        Check((string)Get(list.SelectedItem, "Command") == query && code.Text.Contains("int main()"), "command " + query);
                    }
                    search.Text = " 数组  二维 ";
                    Check((string)Get(list.SelectedItem, "Command") == "/array", "keyword search");
                    search.Text = "/FoR";
                    Check(list.Items.Count == 1 && code.Text.Contains("5050"), "case-insensitive command");
                    var dark = Activator.CreateInstance(assembly.GetType("MiniCpp.Theme"), new object[]{1.0});
                    owner.GetType().GetMethod("ApplyPalette", F).Invoke(owner, new object[]{dark, true});
                    dialog.ClientSize = new Size(610, 410);
                    Capture(dialog, run, "handbook-dark");
                    Check(code.Width >= 250 && code.Height > 120 && code.Styles[Style.Default].BackColor.R < 100, "compact dark preview");
                    search.Text = "/BFS";
                    Check(list.Items.Count == 0 && !code.Visible && code.Text == "", "no results");
                    if (bool.Parse(args[2])) {
                        dialog.GetType().GetMethod("UpdateBook", F).Invoke(dialog, new object[]{notice, null});
                        var timer = Stopwatch.StartNew();
                        while (notice.Text.Contains("正在更新") && timer.ElapsedMilliseconds < 30000) {
                            Application.DoEvents();
                            Thread.Sleep(15);
                        }
                        Check(list.Items.Count == 1 && code.Text.Contains("dist[3]"), "live download: " + notice.Text);
                    } else Install(type, full, CancellationToken.None);
                    dialog.Close();
                }
                Check(File.ReadAllBytes(path).SequenceEqual(full), "unexpected updated bytes");
                foreach (var bad in new[]{"<Handbook>", "<!DOCTYPE x><x/>", "<Handbook version='1'/>", Encoding.UTF8.GetString(full).Replace("/bfs", "/for")}) {
                    try { Install(type, Encoding.UTF8.GetBytes(bad), CancellationToken.None); throw new Exception("accepted malformed handbook"); }
                    catch (TargetInvocationException ex) { Check(ex.InnerException is InvalidDataException || ex.InnerException is System.Xml.XmlException, ex.ToString()); }
                }
                source.SetAttributeValue("version", (int)source.Attribute("version") + 1);
                var newer = Encoding.UTF8.GetBytes(source.ToString());
                try { Install(type, newer, new CancellationToken(true)); throw new Exception("installed after cancellation"); }
                catch (TargetInvocationException ex) { Check(ex.InnerException is OperationCanceledException, ex.ToString()); }
                Check(File.ReadAllBytes(path).SequenceEqual(full), "bad update overwrote local copy");
                Install(type, newer, CancellationToken.None);
                Install(type, full, CancellationToken.None);
                Check(File.ReadAllBytes(path).SequenceEqual(newer), "downgrade");
                using (var again = Open(owner)) {
                    Check(((ListBox)Get(again, "results")).Items.Count == total, "full handbook missing on reopen");
                    ((TextBox)Get(again, "search")).Text = "最短路";
                    Check(((ListBox)Get(again, "results")).Items.Count >= 2, "full keyword search");
                    Capture(again, run, "handbook-full");
                    again.Close();
                }
                File.WriteAllText(path, "<broken>");
                using (var fallback = Open(owner)) {
                    Check(((ListBox)Get(fallback, "results")).Items.Count == basic, "fallback to bundled entries");
                    fallback.Close();
                }
                owner.Close();
            }
            Console.WriteLine("PASS: handbook UI, local search, install, cancellation, downgrade protection, reopen and fallback: " + run);
            return 0;
        } catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
    }
}
