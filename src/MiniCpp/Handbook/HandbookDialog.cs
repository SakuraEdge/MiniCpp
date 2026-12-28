using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using System.Xml;

namespace MiniCpp {
    internal sealed class HandbookDialog : Form {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr SendMessage(IntPtr handle, int message, IntPtr wParam, string text);

        readonly TextBox search = new TextBox { Dock = DockStyle.Fill, BorderStyle = BorderStyle.None,
            AccessibleName = "搜索关键词或指令", MaxLength = 120, Margin = new Padding(0, 10, 0, 9) };
        readonly ListBox results = new ListBox { Dock = DockStyle.Fill, BorderStyle = BorderStyle.None,
            IntegralHeight = false, DrawMode = DrawMode.OwnerDrawFixed, AccessibleName = "手册目录", Margin = Padding.Empty };
        readonly Panel sidebar = new Panel { Dock = DockStyle.Fill, Padding = new Padding(8, 8, 8, 4), Margin = Padding.Empty };
        readonly TableLayoutPanel detail = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 4,
            Padding = new Padding(18, 14, 16, 14), Margin = Padding.Empty };
        readonly Label heading = new Label { AutoSize = true, UseMnemonic = false, Margin = new Padding(0, 0, 0, 4) };
        readonly Label category = new Label { AutoSize = true, UseMnemonic = false, Margin = new Padding(0, 0, 0, 5) };
        readonly Label note = new Label { AutoSize = true, UseMnemonic = false, Dock = DockStyle.Fill, Margin = new Padding(0, 6, 0, 14) };
        readonly Label count = new Label { Dock = DockStyle.Bottom, Padding = new Padding(8, 0, 0, 0), TextAlign = ContentAlignment.MiddleLeft };
        readonly LinkLabel update = new LinkLabel { AutoSize = true, Dock = DockStyle.Fill, LinkBehavior = LinkBehavior.HoverUnderline,
            Margin = new Padding(0, 1, 0, 0), Padding = new Padding(15, 7, 10, 9), UseMnemonic = false };
        readonly ToolStrip copyBar = Ui.Strip(Ui.Soft, false);
        readonly SourceDocument preview = new SourceDocument("", 0);
        readonly CancellationTokenSource lifetime = new CancellationTokenSource();
        readonly ToolStripButton copy;
        readonly TableLayoutPanel layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 3 };
        readonly TableLayoutPanel searchBar = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 3,
            Margin = new Padding(0, 0, 0, 1) };
        readonly Button clear = new Button { FlatStyle = FlatStyle.Flat, TabStop = false, Dock = DockStyle.Fill,
            Margin = Padding.Empty, AccessibleName = "清空搜索" };
        readonly ToolTip tips = new ToolTip();
        Handbook book;

        internal HandbookDialog() {
            Text = "自查手册";
            AutoScaleDimensions = new SizeF(96, 96);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(850, 580);
            MinimumSize = new Size(590, 410);
            ShowInTaskbar = MinimizeBox = false;
            StartPosition = FormStartPosition.CenterParent;
            Icon = new Icon(Path.Combine(Ui.Assets, "mini-cpp.ico"));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 224));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            searchBar.RowCount = 1;
            searchBar.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            searchBar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 44));
            searchBar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            searchBar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 40));
            var glass = new Panel { Dock = DockStyle.Fill, Margin = Padding.Empty };
            glass.Paint += (s,e) => PaintIcon(glass, e.Graphics, "search");
            glass.Click += (s,e) => search.Focus();
            clear.FlatAppearance.BorderSize = 0;
            clear.Paint += (s,e) => PaintIcon(clear, e.Graphics, "x");
            tips.SetToolTip(clear, clear.AccessibleName);
            clear.Click += (s,e) => { search.Clear(); search.Focus(); };
            searchBar.Controls.Add(glass, 0, 0);
            searchBar.Controls.Add(search, 1, 0);
            searchBar.Controls.Add(clear, 2, 0);
            layout.Controls.Add(searchBar, 0, 0);
            layout.SetColumnSpan(searchBar, 2);
            sidebar.Controls.Add(results);
            sidebar.Controls.Add(count);
            layout.Controls.Add(sidebar, 0, 1);
            layout.Controls.Add(detail, 1, 1);
            layout.Controls.Add(update, 0, 2);
            layout.SetColumnSpan(update, 2);
            Controls.Add(layout);

            detail.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            detail.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            for (int i = 0; i < 3; ++i) detail.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            detail.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            detail.Controls.Add(category, 0, 0);
            detail.Controls.Add(heading, 0, 1);
            copy = Ui.Button("copy", "复制代码", CopyCode);
            copy.AutoSize = true;
            copy.DisplayStyle = ToolStripItemDisplayStyle.ImageAndText;
            copy.Text = "复制代码";
            copyBar.Renderer = new FlatStrip { ShowBorder = false };
            copyBar.AutoSize = true;
            copyBar.Dock = DockStyle.None;
            copyBar.Margin = Padding.Empty;
            copyBar.Items.Add(copy);
            detail.Controls.Add(copyBar, 1, 0);
            detail.SetRowSpan(copyBar, 2);
            detail.Controls.Add(note, 0, 2);
            detail.SetColumnSpan(note, 2);
            preview.Gutter.Visible = false;
            preview.Edit.AccessibleName = "示例代码";
            preview.Edit.WrapMode = ScintillaNET.WrapMode.Word;
            preview.Edit.IndentationGuides = ScintillaNET.IndentView.None;
            preview.Edit.HScrollBar = false;
            preview.Surface.Margin = Padding.Empty;
            detail.Controls.Add(preview.Surface, 0, 3);
            detail.SetColumnSpan(preview.Surface, 2);

            search.HandleCreated += (s,e) => SendMessage(search.Handle, 0x1501, (IntPtr)1, "搜索关键词或指令，如 数组、/for");
            search.TextChanged += (s,e) => Filter(null);
            search.KeyDown += SearchKey;
            results.DrawItem += DrawResult;
            results.SelectedIndexChanged += (s,e) => ShowEntry();
            update.LinkClicked += UpdateBook;
            DpiChanged += (s,e) => BeginInvoke((Action)RefreshFonts);
            Shown += (s,e) => { RefreshFonts(); ApplyTheme(Theme.Current); FocusSearch(); };
            bool damaged;
            book = Handbook.Load(out damaged);
            RefreshFonts();
            Filter(null);
            if (damaged) Notice("本地手册无法读取，已使用基础版。", "重新下载");
            else if (book.Full) Notice("已使用完整版。", "检查更新");
            else Notice("有完整版可更新，是否更新？", "立即更新");
            ApplyTheme(Theme.Current);
        }

        int Px(int logical) { return (logical * DeviceDpi + 48) / 96; }
        void PaintIcon(Control control, Graphics g, string art) {
            int size = Px(17);
            FlatStrip.DrawIcon(g, Ui.Art(art), new Rectangle((control.Width - size) / 2, (control.Height - size) / 2, size, size));
        }

        internal void RefreshFonts() {
            if (IsDisposed) return;
            Font = copyBar.Font = FontSettings.Get(10, false, DeviceDpi);
            category.Font = count.Font = update.Font = FontSettings.Get(9, false, DeviceDpi);
            heading.Font = FontSettings.Get(15, false, DeviceDpi);
            copyBar.ImageScalingSize = new Size(Px(15), Px(15));
            count.Height = Px(30);
            results.ItemHeight = Math.Max(Px(32), Font.Height + Px(10));
            preview.ApplyDisplay(DeviceDpi, 11);
        }

        internal void ApplyTheme(Theme p) {
            layout.BackColor = p.Line;
            sidebar.BackColor = results.BackColor = update.BackColor = p.Soft;
            searchBar.BackColor = search.BackColor = clear.BackColor = detail.BackColor = copyBar.BackColor = p.Paper;
            clear.FlatAppearance.MouseOverBackColor = p.Hover;
            ForeColor = search.ForeColor = results.ForeColor = copyBar.ForeColor = p.Ink;
            category.ForeColor = update.LinkColor = update.VisitedLinkColor = p.Accent;
            note.ForeColor = count.ForeColor = update.ForeColor = p.Muted;
            update.ActiveLinkColor = p.Ink;
            preview.ApplyTheme(p);
            Theme.CaptionTheme(this, p.Amount >= 0.5);
            results.Invalidate();
        }

        void DrawResult(object sender, DrawItemEventArgs e) {
            if (e.Index < 0 || e.Index >= results.Items.Count) return;
            var palette = Theme.Current;
            var entry = (HandbookEntry)results.Items[e.Index];
            bool selected = (e.State & DrawItemState.Selected) != 0;
            var bounds = e.Bounds;
            using (var brush = new SolidBrush(selected ? palette.Active : palette.Soft)) e.Graphics.FillRectangle(brush, bounds);
            bounds.Inflate(-Px(8), 0);
            var flags = TextFormatFlags.NoPrefix | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis;
            TextRenderer.DrawText(e.Graphics, entry.Title, results.Font, bounds, selected ? palette.Accent : palette.Ink, flags);
        }

        internal void FocusSearch() { Activate(); search.Focus(); search.SelectAll(); }
        protected override bool ProcessCmdKey(ref Message msg, Keys key) {
            if (key == Keys.Escape) { Close(); return true; }
            if (key == (Keys.Control | Keys.F) || key == Keys.F1) { FocusSearch(); return true; }
            return base.ProcessCmdKey(ref msg, key);
        }
        void SearchKey(object sender, KeyEventArgs e) {
            if (e.KeyCode != Keys.Up && e.KeyCode != Keys.Down && e.KeyCode != Keys.Enter) return;
            e.SuppressKeyPress = true;
            if (results.Items.Count == 0) return;
            if (e.KeyCode == Keys.Enter) results.Focus();
            else results.SelectedIndex = Math.Min(results.Items.Count - 1, Math.Max(0, results.SelectedIndex + (e.KeyCode == Keys.Down ? 1 : -1)));
        }

        void Filter(string keep) {
            clear.Visible = search.TextLength > 0;
            var matches = book.Search(search.Text).ToArray();
            results.BeginUpdate();
            try {
                results.Items.Clear();
                results.Items.AddRange(matches);
                if (matches.Length > 0) results.SelectedIndex = Math.Max(0, Array.FindIndex(matches, x => x.Command == keep));
                else ShowEntry();
                count.Text = "共 " + matches.Length + " 条";
            } finally { results.EndUpdate(); }
        }

        void ShowEntry() {
            var entry = results.SelectedItem as HandbookEntry;
            copyBar.Visible = preview.Surface.Visible = entry != null;
            copy.Text = "复制代码";
            category.Text = entry == null ? "" : entry.Group + "   ·   " + entry.Command;
            heading.Text = entry == null ? "没有匹配的条目" : entry.Title;
            note.Text = entry == null ? "换个关键词，或清空搜索查看全部条目。" : entry.Note;
            var edit = preview.Edit;
            edit.ReadOnly = false;
            edit.Text = entry == null ? "" : entry.Code;
            edit.EmptyUndoBuffer();
            edit.GotoPosition(0);
            edit.ReadOnly = true;
        }

        void CopyCode() {
            var entry = results.SelectedItem as HandbookEntry;
            if (entry == null) return;
            try { Clipboard.SetText(entry.Code.Replace("\n", "\r\n")); copy.Text = "已复制"; }
            catch (ExternalException) { copy.Text = "重试复制"; }
        }

        void Notice(string text, string action) {
            update.Links.Clear();
            update.Text = text + "  " + action;
            if (action.Length > 0) update.Links.Add(text.Length + 2, action.Length);
        }

        async void UpdateBook(object sender, LinkLabelLinkClickedEventArgs e) {
            Notice("正在更新手册…", "");
            try {
                var next = await Handbook.UpdateAsync(lifetime.Token);
                if (IsDisposed) return;
                var selected = results.SelectedItem as HandbookEntry;
                bool unchanged = book.Full && book.Version == next.Version;
                book = next;
                Filter(selected == null ? null : selected.Command);
                Notice(unchanged ? "已是最新版本。" : "已更新至完整版。", "检查更新");
            } catch (Exception ex) {
                if (IsDisposed) return;
                if (ex is OperationCanceledException || ex is HttpRequestException) Notice("下载失败，请检查网络。", "重试");
                else if (ex is XmlException || ex is InvalidDataException) Notice("下载的手册无效，已保留原版。", "重试");
                else if (ex is IOException || ex is UnauthorizedAccessException) Notice("无法保存手册，已保留原版。", "重试");
                else throw;
            }
        }

        protected override void Dispose(bool disposing) {
            if (disposing && !IsDisposed) {
                lifetime.Cancel();
                lifetime.Dispose();
                tips.Dispose();
                preview.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}
