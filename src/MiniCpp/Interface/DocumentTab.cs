using System;
using System.Drawing;
using System.Windows.Forms;

namespace MiniCpp {
    internal sealed class DocumentTab : ToolStripButton {
        readonly Action close;
        readonly string description;
        bool hover, overClose, closePressed;
        int iconSize;

        internal DocumentTab(SourceDocument document, Action close) {
            this.close = close;
            Tag = document;
            Image = Ui.Art("cpp-file-48");
            DisplayStyle = ToolStripItemDisplayStyle.ImageAndText;
            Margin = Padding.Empty;
            AutoToolTip = false;
            description = document.FullPath ?? document.Name + " · 未保存";
            ToolTipText = description;
        }

        internal void SetMetrics(int dpi) {
            iconSize = (int)Math.Round(15 * dpi / 96.0);
            int gap = (int)Math.Round(5 * dpi / 96.0);
            Padding = new Padding(gap, 0, iconSize + 2 * gap, 0);
        }

        internal Rectangle CloseBounds {
            get { return new Rectangle(Width - Padding.Right, 0, Padding.Right, Height); }
        }

        void Track(bool inside, bool onClose) {
            if (hover == inside && overClose == onClose) return;
            hover = inside;
            overClose = onClose;
            ToolTipText = overClose ? "关闭文件" : description;
            Invalidate();
        }

        protected override void OnMouseEnter(EventArgs e) {
            base.OnMouseEnter(e);
            Track(true, false);
        }

        protected override void OnMouseMove(MouseEventArgs e) {
            base.OnMouseMove(e);
            Track(true, CloseBounds.Contains(e.Location));
        }

        protected override void OnMouseLeave(EventArgs e) {
            base.OnMouseLeave(e);
            closePressed = false;
            Track(false, false);
        }

        protected override void OnMouseDown(MouseEventArgs e) {
            closePressed = e.Button == MouseButtons.Left && CloseBounds.Contains(e.Location);
            base.OnMouseDown(e);
        }

        protected override void OnClick(EventArgs e) {
            // ToolStrip dispatches Click before MouseUp. A close press must not select the tab.
            if (!closePressed) base.OnClick(e);
        }

        protected override void OnMouseUp(MouseEventArgs e) {
            bool shouldClose = e.Button == MouseButtons.Middle ||
                (e.Button == MouseButtons.Left && closePressed && CloseBounds.Contains(e.Location));
            closePressed = false;
            base.OnMouseUp(e);
            if (shouldClose) close();
        }

        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            if (!hover && (Owner == null || Owner.Items.Count > 2)) return;
            var area = CloseBounds;
            var icon = new Rectangle(area.Left + (area.Width - iconSize) / 2,
                (area.Height - iconSize) / 2, iconSize, iconSize);
            if (overClose) {
                var background = Rectangle.Inflate(icon, iconSize / 6, iconSize / 6);
                using (var brush = new SolidBrush(Theme.Current.Active))
                    e.Graphics.FillRectangle(brush, background);
            }
            FlatStrip.DrawIcon(e.Graphics, Ui.Art("x"), icon);
        }
    }
}
