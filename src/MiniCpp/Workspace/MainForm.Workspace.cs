using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace MiniCpp {
    internal sealed partial class MainForm {
        bool workspaceReady, positioning, dragged, fittingTools;
        ToolStripMenuItem outputMenu;
        ToolStripStatusLabel restoreOutput;
        ToolStripButton foldOutput;
        readonly List<int> issueStarts=new List<int>();
        List<Diagnostic> shownIssues;

        int displayDpi = 96;
        bool displayRefreshQueued, forceDisplayRefresh;
        int Px(int logical){return Math.Max(1,(int)Math.Round(logical*displayDpi/96.0));}

        internal static int ScreenScale(int dpi, Size pixels) {
            // A high-resolution monitor at 100% still needs a readable logical UI.
            // Never reduce the real Windows DPI: that made 2K displays look undersized.
            int shortSide = Math.Min(pixels.Width, pixels.Height);
            int resolutionDpi = (int)Math.Round(96.0 * shortSide / 1080.0);
            return Math.Max(dpi, resolutionDpi);
        }

        void RefreshDisplay(bool force) {
            if (!workspaceReady || closing || !IsHandleCreated) return;
            forceDisplayRefresh |= force;
            if (displayRefreshQueued) return;
            displayRefreshQueued = true;
            // Let WinForms finish the monitor move and automatic control scaling first.
            BeginInvoke((MethodInvoker)delegate {
                displayRefreshQueued = false;
                if (IsDisposed || closing || WindowState == FormWindowState.Minimized) return;
                int dpi = ScreenScale(DeviceDpi, Screen.FromHandle(Handle).Bounds.Size);
                bool refresh = forceDisplayRefresh || dpi != displayDpi;
                forceDisplayRefresh = false;
                if (refresh) ApplyDisplayMetrics(dpi);
            });
        }

        protected override void WndProc(ref Message m) {
            const int WmDisplayChange = 0x007e;
            base.WndProc(ref m);
            if (m.Msg == WmDisplayChange) RefreshDisplay(true);
        }
        void SizeIconButtons(ToolStrip strip,int width,int height){foreach(ToolStripButton b in strip.Items.OfType<ToolStripButton>())if(b.DisplayStyle==ToolStripItemDisplayStyle.Image)b.Size=new Size(Px(width),Px(height));}
        void SetupWorkspace(StatusStrip foot){
            foldOutput=Ui.Button("chevron-down","收起底部面板 · Ctrl+J",ToggleOutput);foldOutput.Alignment=ToolStripItemAlignment.Right;outputTabs.Items.Add(foldOutput);
            var fonts=Ui.Button("settings-2","设置 · 字体与字号",ShowFontSettings);fonts.Alignment=ToolStripItemAlignment.Right;outputTabs.Items.Add(fonts);
            restoreOutput=new ToolStripStatusLabel{IsLink=true,DisplayStyle=ToolStripItemDisplayStyle.Image,Image=Ui.Art("chevron-down"),AccessibleName="展开底部面板",ToolTipText="展开底部面板 · Ctrl+J",Visible=false};
            var up=new Bitmap(restoreOutput.Image);up.RotateFlip(RotateFlipType.Rotate180FlipNone);restoreOutput.Image=up;foot.Disposed+=(s,e)=>up.Dispose();restoreOutput.Click+=(s,e)=>ToggleOutput();foot.Items.Add(restoreOutput);
            horizontal.FixedPanel=FixedPanel.Panel2;
            horizontal.SplitterMoving+=(s,e)=>dragged=true;
            horizontal.SplitterMoved+=(s,e)=>{if(workspaceReady&&!positioning&&dragged&&!horizontal.Panel2Collapsed){int space=horizontal.ClientSize.Height-horizontal.SplitterWidth;if(space>0)prefs.OutputPercent=Math.Max(1,Math.Min(99,(int)Math.Round(100.0*horizontal.Panel2.Height/space)));}dragged=false;};
            horizontal.SizeChanged+=(s,e)=>LayoutOutput();tools.SizeChanged+=(s,e)=>FitToolbar();
            horizontal.Paint+=(s,e)=>{if(horizontal.Panel2Collapsed)return;var r=horizontal.SplitterRectangle;using(var pen=new Pen(Color.FromArgb(163,169,174),Px(2)))e.Graphics.DrawLine(pen,r.Width/2-Px(17),r.Top+r.Height/2,r.Width/2+Px(17),r.Top+r.Height/2);};
            DpiChanged += (s, e) => RefreshDisplay(true);
            LocationChanged += (s, e) => RefreshDisplay(false);
            SizeChanged += (s, e) => RefreshDisplay(false);
        }
        void ApplyMetrics() {
            if (workspaceReady && !closing)
                ApplyDisplayMetrics(ScreenScale(DeviceDpi, Screen.FromHandle(Handle).Bounds.Size));
        }

        void ApplyDisplayMetrics(int dpi) {
            positioning = true;
            displayDpi = dpi;
            SuspendLayout();
            try {
                ApplyTextSizes();
                int line = TextRenderer.MeasureText("C++17", tools.Font).Height;
                int icon = prefs.LargeTools ? 24 : 19;
                int hit = prefs.LargeTools ? 40 : 36;
                tools.SuspendLayout();
                tools.ImageScalingSize = new Size(Px(icon), Px(icon));
                tools.Height = Math.Max(Px(hit + 2), line + Px(12));
                tools.Padding = new Padding(Px(5), Px(1), Px(5), Px(1));
                SizeIconButtons(tools, hit, hit - 2);
                int ctrlH = Math.Max(Px(26), line + Px(6));
                language.Size = new Size(Math.Max(Px(74), TextRenderer.MeasureText("C++17", tools.Font).Width + Px(24)), ctrlH);
                optimize.DisplayDpi = dpi;
                optimize.Size = new Size(TextRenderer.MeasureText("O2", tools.Font).Width + Px(39), ctrlH);
                language.Margin = optimize.Margin = new Padding(Px(2), 0, Px(2), 0);
                tools.ResumeLayout();
                FitToolbar();

                tabs.ImageScalingSize = new Size(Px(17), Px(17));
                tabs.Height = Math.Max(Px(32), line + Px(8));
                tabs.Padding = new Padding(Px(5), 0, Px(4), 0);
                foreach (var tab in tabs.Items.OfType<DocumentTab>()) tab.SetMetrics(dpi);
                SizeIconButtons(tabs, 32, 28);
                outputTabs.ImageScalingSize = new Size(Px(16), Px(16));
                outputTabs.Height = Math.Max(Px(32), line + Px(8));
                SizeIconButtons(outputTabs, 34, 27);
                output.Padding = new Padding(Px(10), Px(5), Px(10), Px(4));
                restoreOutput.Owner.ImageScalingSize = new Size(Px(19), Px(19));
                horizontal.SplitterWidth = Px(8);
                vertical.SplitterWidth = Px(6);
                foreach (var doc in docs) SizeEditor(doc);
                foreach (var strip in vertical.Panel2.Controls.OfType<ToolStrip>()) {
                    strip.ImageScalingSize = new Size(Px(22), Px(22));
                    strip.Height = Px(38);
                    SizeIconButtons(strip, 36, 32);
                }
            } finally {
                ResumeLayout(true);
                positioning = false;
            }
            LayoutOutput();
        }
        void SizeEditor(SourceDocument d){d.ApplyDisplay(displayDpi,prefs.FontSizes[FontSettings.Source]);}
        void EditorZoomChanged(SourceDocument d){
            if(closing||current!=d||d.Edit.Zoom==0)return;
            // Native zoom is a point offset. Fold it into the same absolute setting used by the dialog.
            int points=FontSettings.Clamp(prefs.FontSizes[FontSettings.Source]+d.Edit.Zoom);
            if(points==prefs.FontSizes[FontSettings.Source]){SizeEditor(d);return;}
            prefs.FontSizes[FontSettings.Source]=points;
            foreach(var doc in docs)SizeEditor(doc);
            if(!prefs.Save())Say("字号已应用，但未能保存到本机。请检查设置目录的写入权限。");
        }
        void ShowFontSettings() {
            using (var dialog = new FontSettingsDialog(prefs)) {
                if (dialog.ShowDialog(this) != DialogResult.OK) return;
                dialog.Apply(prefs);
            }
            ApplyMetrics();
            if (!prefs.Save()) Error("字体与字号已应用，但未能保存到本机。请检查设置目录的写入权限。");
        }
        void ApplyTextSizes() {
            FontSettings.Use(prefs);
            Font = Ui.TextFont;
            if (finder != null && !finder.IsDisposed) finder.Font = Ui.TextFont;
            if (handbook != null && !handbook.IsDisposed) handbook.RefreshFonts();
            int[] sizes = prefs.FontSizes;
            var ui = FontSettings.Get(sizes[0], false, displayDpi);
            menu.Font = tabs.Font = tools.Font = outputTabs.Font = status.Owner.Font = ui;
            foreach (ToolStripMenuItem item in menu.Items) item.DropDown.Font = ui;
            language.DropDown.Font = ui;
            foreach (var strip in vertical.Panel2.Controls.OfType<ToolStrip>()) strip.Font = ui;
            issues.ContextMenuStrip.Font = ui;
            log.Font = FontSettings.Get(sizes[3], true, displayDpi);
            transcript.SetFonts(ui, FontSettings.Get(sizes[4], true, displayDpi), displayDpi);
            locals.Font = FontSettings.Get(sizes[5], true, displayDpi);
            stateLabel.Font = frameLabel.Font = FontSettings.Get(sizes[5], false, displayDpi);
            int debugHeight = TextRenderer.MeasureText("变量", stateLabel.Font).Height;
            stateLabel.Height = debugHeight + Px(5);
            stateLabel.Parent.Height = stateLabel.Height + debugHeight + Px(18);
            issues.Font = FontSettings.Get(sizes[2], false, displayDpi);
            shownIssues = null;
            if (current != null) RecolorIssues();
        }
        static bool BuildIcon(string name){return name=="compile"||name=="run"||name=="compile-and-run"||name=="rebuild";}
        void FitToolbar(){if(!workspaceReady||fittingTools)return;fittingTools=true;
            try{int hit=Px(prefs.LargeTools?40:36),reserve=language.Width+optimize.Width+hit+Px(64);bool narrow=tools.ClientSize.Width<14*hit+reserve;bool small=tools.ClientSize.Width<7*hit+reserve;
                tools.SuspendLayout();foreach(ToolStripItem item in tools.Items){if(item is ToolStripSeparator){item.Available=!narrow;continue;}
                    if(item==language||item==optimize||item==themeButton||BuildIcon(item.Name))item.Overflow=ToolStripItemOverflow.Never;
                    else if(narrow&&(small||item.Name!="save"&&item.Name!="folder-open"&&item.Name!="book-open"))item.Overflow=ToolStripItemOverflow.Always;
                    else item.Overflow=ToolStripItemOverflow.AsNeeded;
                }tools.ResumeLayout();
            }finally{fittingTools=false;}}
        void LayoutOutput(){if(!workspaceReady||positioning||horizontal.Panel2Collapsed||WindowState==FormWindowState.Minimized)return;
            int space=horizontal.ClientSize.Height-horizontal.SplitterWidth;if(space<30)return;positioning=true;
            try{int top=Math.Min(Px(100),space/3),bottom=Math.Min(Px(86),space/3);
                horizontal.Panel1MinSize=top;horizontal.Panel2MinSize=bottom;
                int desired=space*(100-prefs.OutputPercent)/100;
                horizontal.SplitterDistance=Math.Max(top,Math.Min(space-bottom,desired));
            }finally{positioning=false;}}
        void SetOutputVisible(bool visible,bool remember){if(remember){prefs.OutputCollapsed=!visible;prefs.Save();}horizontal.Panel2Collapsed=!visible;restoreOutput.Visible=!visible;if(visible)LayoutOutput();else if(current!=null)current.Edit.Focus();}
        void ToggleOutput(){SetOutputVisible(horizontal.Panel2Collapsed,true);}
        void OpenView(int index){SetOutputVisible(true,true);View(index);}

        void SetupIssues(){issues.Dock=DockStyle.Fill;issues.BorderStyle=BorderStyle.None;issues.BackColor=Color.White;issues.Font=Ui.TextFont;issues.WordWrap=true;issues.ReadOnly=true;issues.DetectUrls=false;issues.AccessibleName="编译问题与中文修改建议";
            issues.DoubleClick+=(s,e)=>JumpIssue(true);issues.KeyDown+=(s,e)=>{if(e.KeyCode==Keys.Enter){JumpIssue(true);e.SuppressKeyPress=true;}};
            issues.MouseDown+=(s,e)=>{if(e.Button==MouseButtons.Right)issues.Select(issues.GetCharIndexFromPosition(e.Location),0);};
            var ctx=new ContextMenuStrip();ctx.Items.Add("定位建议检查处",null,(s,e)=>JumpIssue(true));ctx.Items.Add("定位编译器报告位置",null,(s,e)=>JumpIssue(false));issues.ContextMenuStrip=ctx;
        }
        void IssueText(string text,Color color){issues.Select(issues.TextLength,0);issues.SelectionFont=issues.Font;issues.SelectionColor=color;issues.SelectedText=text;}
        void RenderIssues(List<Diagnostic> problems){if(shownIssues==problems&&issueStarts.Count==problems.Count)return;shownIssues=problems;issues.Clear();issueStarts.Clear();
            foreach(var d in problems){issueStarts.Add(issues.TextLength);int line=d.HintLine>0?d.HintLine:d.Line,col=d.HintColumn>0?d.HintColumn:d.Column;
                string level=d.Severity=="note"?"说明":d.Severity=="warning"?"警告":"错误";
                string loc=line>0?Path.GetFileName(d.File)+" · 第 "+line+" 行"+(col>0?"，第 "+col+" 列":""):"";
                IssueText(level+"    "+loc+"\n",level=="错误"?Theme.Current.Error:Ui.Accent);
                if(!string.IsNullOrEmpty(d.Suggestion))IssueText(d.Suggestion+"\n",Ui.Ink);
                IssueText((d.Message.StartsWith("U+",StringComparison.Ordinal)?"字符: ":"GCC: ")+d.Message+"\n\n",Ui.Muted);
            }issues.Select(0,0);issues.ScrollToCaret();}
    }
}
