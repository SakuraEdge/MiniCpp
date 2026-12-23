using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace MiniCpp {
    internal static class FontSettings {
        internal const int Source=1, Minimum=8, Maximum=24;
        internal static int Clamp(int points){return Math.Max(Minimum,Math.Min(Maximum,points));}
        internal static readonly string[] Keys={"uiPt","sourcePt","issuePt","logPt","runIoPt","debugPt"};
        internal static readonly int[] Defaults={10,11,13,12,14,11};
        static readonly string[] Labels={"菜单、标签和状态栏","代码和行号","问题与中文建议","编译日志","运行输入与输出","调试变量"};
        static readonly Dictionary<string,Font> cache=new Dictionary<string,Font>();
        internal static readonly string UiFamily = FirstInstalled("Noto Sans SC", "Microsoft YaHei UI", "Microsoft YaHei");
        internal static readonly string CodeFamily = FirstInstalled("Sarasa Mono SC", "Noto Sans Mono CJK SC",
            "Source Han Mono SC", "NSimSun", UiFamily);
        // WinForms establishes process DPI awareness while creating the first window.
        // Query the desktop baseline only when the window is ready for layout.
        static readonly Lazy<int> SystemDpi = new Lazy<int>(ReadSystemDpi);

        static string FirstInstalled(params string[] names) {
            foreach (string name in names) {
                try {
                    using (var family = new FontFamily(name)) {
                        if (family.IsStyleAvailable(FontStyle.Regular)) return name;
                    }
                } catch (ArgumentException) { }
            }
            return SystemFonts.MessageBoxFont.Name;
        }

        [DllImport("user32.dll")]
        static extern int GetDpiForSystem();

        static int ReadSystemDpi() {
            try { return GetDpiForSystem(); }
            catch (EntryPointNotFoundException) {
                using (var graphics = Graphics.FromHwnd(IntPtr.Zero))
                    return (int)Math.Round(graphics.DpiY);
            }
        }

        // Both GDI fonts and the bundled Scintilla convert points using the system DPI.
        internal static float DisplayPoints(int points, int dpi) {
            return points * (float)dpi / SystemDpi.Value;
        }

        internal static Font Get(int points, bool mono, int dpi) {
            string family = mono ? CodeFamily : UiFamily;
            string key = family + ":" + points + ":" + dpi;
            Font font;
            if (!cache.TryGetValue(key, out font)) {
                font = new Font(family, DisplayPoints(points, dpi), FontStyle.Regular, GraphicsUnit.Point);
                cache.Add(key, font);
            }
            return font;
        }
        internal static bool Edit(IWin32Window owner,int[] values){using(var w=new Form{Text="字体大小",Font=Ui.TextFont,AutoScaleDimensions=new SizeF(96,96),AutoScaleMode=AutoScaleMode.Dpi,StartPosition=FormStartPosition.CenterParent,FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false,ShowInTaskbar=false,AutoSize=true,AutoSizeMode=AutoSizeMode.GrowAndShrink}){
            var body=new TableLayoutPanel{AutoSize=true,ColumnCount=3,Padding=new Padding(16)};var nums=new NumericUpDown[values.Length];
            for(int i=0;i<nums.Length;i++){nums[i]=new NumericUpDown{Minimum=Minimum,Maximum=Maximum,Value=values[i],Width=60};body.Controls.Add(new Label{Text=Labels[i],Anchor=AnchorStyles.Left,AutoSize=true,Margin=new Padding(0,5,26,5)},0,i);body.Controls.Add(nums[i],1,i);body.Controls.Add(new Label{Text="pt",AutoSize=true,Anchor=AnchorStyles.Left,ForeColor=Ui.Muted},2,i);}
            var row=new FlowLayoutPanel{AutoSize=true,Margin=new Padding(0,12,0,0)};var reset=new Button{Text="恢复默认",AutoSize=true};var ok=new Button{Text="确定",AutoSize=true,DialogResult=DialogResult.OK};var cancel=new Button{Text="取消",AutoSize=true,DialogResult=DialogResult.Cancel};reset.Click+=(s,e)=>{for(int i=0;i<nums.Length;i++)nums[i].Value=Defaults[i];};row.Controls.AddRange(new Control[]{reset,ok,cancel});body.Controls.Add(row,0,nums.Length);body.SetColumnSpan(row,3);w.Controls.Add(body);w.AcceptButton=ok;w.CancelButton=cancel;Theme.Dialog(w);w.HandleCreated+=(s,e)=>Theme.CaptionTheme(w,Theme.Current.Amount>=.5);if(w.ShowDialog(owner)!=DialogResult.OK)return false;for(int i=0;i<nums.Length;i++)values[i]=(int)nums[i].Value;return true;
        }}
    }
}
