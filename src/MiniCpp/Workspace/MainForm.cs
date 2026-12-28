using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using ScintillaNET;

namespace MiniCpp {
    internal sealed partial class MainForm:Form {
        readonly List<SourceDocument> docs=new List<SourceDocument>();SourceDocument current,owner;CancellationTokenSource jobToken;DebugSession debug;DebugSnapshot snapshot;bool debuggerRunning,closing,sync;
        readonly Preferences prefs=Preferences.Load();string bin;FindDialog finder;readonly string[] initial;
        readonly ToolStrip tabs=Ui.Strip(Ui.Soft,true),tools=Ui.Strip(Color.White,true),outputTabs=Ui.Strip(Ui.Soft,false);readonly Panel editors=new Panel{Dock=DockStyle.Fill,BackColor=Color.White},output=new Panel{Dock=DockStyle.Fill,BackColor=Color.White,Padding=new Padding(10,8,10,4)};
        readonly SplitContainer vertical=new SplitContainer{Dock=DockStyle.Fill,Orientation=Orientation.Vertical,Panel2Collapsed=true,SplitterWidth=2,BackColor=Ui.Line},horizontal=new SplitContainer{Dock=DockStyle.Fill,Orientation=Orientation.Horizontal,SplitterWidth=2,BackColor=Ui.Line};
        readonly RunRecordView transcript=new RunRecordView();readonly TextBox log=Ui.Viewer();readonly RichTextBox issues=new RichTextBox();readonly ListView locals=new ListView();readonly Label frameLabel=new Label(),stateLabel=new Label();readonly MenuStrip menu=new MenuStrip();ToolStripMenuItem windowMenu,ioMenu;
        readonly ToolStripStatusLabel status=new ToolStripStatusLabel{Spring=true,TextAlign=ContentAlignment.MiddleLeft},position=new ToolStripStatusLabel(),encoding=new ToolStripStatusLabel();readonly ToolStripDropDownButton language=new ToolStripDropDownButton();readonly OptimizationSwitch optimize=new OptimizationSwitch();readonly ToolStripButton[] views=new ToolStripButton[3];int selectedView;readonly System.Windows.Forms.Timer sampler=new System.Windows.Forms.Timer{Interval=900};
        public MainForm(string[] paths){initial=paths;FontSettings.Use(prefs);Text="Mini C++";Font=Ui.TextFont;AutoScaleDimensions=new SizeF(96,96);AutoScaleMode=AutoScaleMode.Dpi;StartPosition=FormStartPosition.CenterScreen;ClientSize=new Size(1080,700);MinimumSize=new Size(400,300);WindowState=FormWindowState.Maximized;BackColor=Color.White;Icon=new Icon(Path.Combine(Ui.Assets,"mini-cpp.ico"));KeyPreview=true;bin=Compiler.FindBin(prefs.Bin);
            MakeMenus();MakeTools();MakeOutput();MakeDebug();vertical.Panel1.Controls.Add(editors);vertical.Panel2.BackColor=Ui.Soft;horizontal.Panel1.Controls.Add(vertical);horizontal.Panel2.Controls.Add(output);horizontal.Panel2.Controls.Add(outputTabs);horizontal.Panel2MinSize=80;
            tabs.Height=32;tabs.Padding=new Padding(5,0,4,0);var foot=new StatusStrip{SizingGrip=false,ShowItemToolTips=true,BackColor=Ui.Soft,ForeColor=Ui.Muted,Font=Ui.TextFont};foot.Items.AddRange(new ToolStripItem[]{status,position,new ToolStripStatusLabel("  空格: 4  "),encoding});SetupWorkspace(foot);
            Controls.Add(horizontal);Controls.Add(tabs);Controls.Add(tools);Controls.Add(menu);Controls.Add(foot);MainMenuStrip=menu;AllowDrop=true;DragEnter+=(s,e)=>{if(e.Data.GetDataPresent(DataFormats.FileDrop))e.Effect=DragDropEffects.Copy;};DragDrop+=(s,e)=>{foreach(string path in (string[])e.Data.GetData(DataFormats.FileDrop))OpenPath(path);};
            SetupTheme();Shown+=(s,e)=>{workspaceReady=true;ApplyMetrics();SetOutputVisible(!prefs.OutputCollapsed,false);if(initial.Length>0)foreach(string path in initial)OpenPath(path);if(docs.Count==0)NewDocument();BeginInvoke((Action)(()=>PortableSetup.ShowFirstRun(this)));};
            sampler.Tick+=async(s,e)=>{var dbg=debug;if(dbg!=null&&prefs.Sampling)await dbg.SampleAsync();};sampler.Start();FormClosing+=OnClosing;
        }
        new ToolStripMenuItem Menu(string title){var m=new ToolStripMenuItem(title);menu.Items.Add(m);return m;}
        ToolStripMenuItem Item(ToolStripMenuItem parent,string label,Keys key,Action action){var i=new ToolStripMenuItem(label);if(key!=Keys.None)i.ShortcutKeys=key;i.Click+=(s,e)=>action();parent.DropDownItems.Add(i);return i;}
        void MakeMenus(){menu.Font=Ui.TextFont;menu.CanOverflow=true;menu.BackColor=Ui.Soft;menu.Renderer=new FlatStrip();menu.Padding=new Padding(5,1,0,1);
            var f=Menu("文件(&F)");Item(f,"新建源文件",Keys.Control|Keys.N,NewDocument);Item(f,"打开…",Keys.Control|Keys.O,OpenChooser);Item(f,"保存",Keys.Control|Keys.S,()=>Save(current,false,false));Item(f,"另存为…",Keys.Control|Keys.Shift|Keys.S,()=>Save(current,true,false));Item(f,"关闭当前文件",Keys.Control|Keys.W,()=>CloseDoc(current));f.DropDownItems.Add(new ToolStripSeparator());Item(f,"退出",Keys.None,Close);
            var ed=Menu("编辑(&E)");Item(ed,"撤销",Keys.Control|Keys.Z,()=>EditAction(x=>x.Undo()));Item(ed,"重做",Keys.Control|Keys.Y,()=>EditAction(x=>x.Redo()));ed.DropDownItems.Add(new ToolStripSeparator());Item(ed,"剪切",Keys.Control|Keys.X,()=>EditAction(x=>x.Cut()));Item(ed,"复制",Keys.Control|Keys.C,()=>EditAction(x=>x.Copy()));Item(ed,"粘贴",Keys.Control|Keys.V,()=>EditAction(x=>x.Paste()));Item(ed,"全选",Keys.Control|Keys.A,()=>EditAction(x=>x.SelectAll()));ed.DropDownItems.Add(new ToolStripSeparator());Item(ed,"增加选区缩进",Keys.None,()=>Indent(1)).ShortcutKeyDisplayString="Tab";Item(ed,"减少选区缩进",Keys.None,()=>Indent(-1)).ShortcutKeyDisplayString="Shift+Tab";Item(ed,"自动缩进选区",Keys.None,()=>Indent(0)).ShortcutKeyDisplayString="Ctrl+Tab";
            var sr=Menu("搜索(&S)");Item(sr,"查找…",Keys.Control|Keys.F,()=>Find(false));Item(sr,"替换…",Keys.Control|Keys.H,()=>Find(true));
            var v=Menu("视图(&V)");Item(v,"运行输出",Keys.None,()=>OpenView(0));Item(v,"编译日志",Keys.None,()=>OpenView(1));Item(v,"问题",Keys.None,()=>OpenView(2));v.DropDownItems.Add(new ToolStripSeparator());outputMenu=Item(v,"底部面板",Keys.Control|Keys.J,ToggleOutput);var large=Item(v,"大号工具栏图标",Keys.None,()=>{prefs.LargeTools=!prefs.LargeTools;ApplyMetrics();prefs.Save();});v.DropDownOpening+=(s,e)=>{outputMenu.Checked=!horizontal.Panel2Collapsed;large.Checked=prefs.LargeTools;};
            var proj=Menu("项目(&P)");Item(proj,"当前源文件属性",Keys.None,()=>{if(current!=null)MessageBox.Show(this,(current.FullPath??"未保存 · 仅在内存中")+"\nC++"+current.Standard+" · "+current.Encoding.WebName,"源文件属性");});
            var run=Menu("运行(&R)");Item(run,"编译",Keys.F9,()=>StartBuild(false,false,false));Item(run,"运行",Keys.F10,RunOnly);Item(run,"编译并运行",Keys.F11,()=>StartBuild(true,false,false));Item(run,"全部重新编译",Keys.F12,()=>StartBuild(false,true,false));run.DropDownItems.Add(new ToolStripSeparator());Item(run,"开始调试 / 继续",Keys.F5,StartOrContinue);Item(run,"逐行执行",Keys.F8,()=>DebugCmd(false));Item(run,"暂停",Keys.Control|Keys.Pause,PauseDebug);Item(run,"切换断点",Keys.F2,()=>{if(current!=null)current.ToggleBreak(current.Edit.CurrentLine);});Item(run,"停止",Keys.Shift|Keys.F5,Stop);
            var t=Menu("工具(&T)");Item(t,"编译工具链…",Keys.None,ChooseBin);var sm=Item(t,"运行中采样变量",Keys.None,()=>{prefs.Sampling=!prefs.Sampling;if(debug!=null)debug.LiveSampling=prefs.Sampling;prefs.Save();});t.DropDownOpening+=(s,e)=>sm.Checked=prefs.Sampling;
            ioMenu=new ToolStripMenuItem("输入输出模式");t.DropDownItems.Add(ioMenu);foreach(InputMode mode in Enum.GetValues(typeof(InputMode))){var val=mode;var i=Item(ioMenu,mode==InputMode.Auto?"自动识别":mode==InputMode.Console?"标准输入输出":"文件输入输出",Keys.None,()=>{if(current!=null)current.IO=val;});i.Tag=mode;}ioMenu.DropDownOpening+=(s,e)=>{foreach(ToolStripMenuItem i in ioMenu.DropDownItems)i.Checked=current!=null&&current.IO==(InputMode)i.Tag;};
            var cvs=Menu("CVS");Item(cvs,"单文件模式未关联 CVS 仓库",Keys.None,delegate{}).Enabled=false;windowMenu=Menu("窗口(&W)");windowMenu.DropDownOpening+=(s,e)=>{windowMenu.DropDownItems.Clear();foreach(var d in docs){var item=Item(windowMenu,d.Name.Replace("&","&&"),Keys.None,()=>Activate(d));item.Checked=d==current;}};
            var settings=Menu("设置(&I)");Item(settings,"字体与字号…",Keys.None,ShowFontSettings);Item(settings,"框架与快捷指令…",Keys.None,()=>{using(var dialog=new TemplateSettingsDialog())dialog.ShowDialog(this);});var dark=Item(settings,"暗色主题",Keys.None,ToggleTheme);settings.DropDownOpening+=(s,e)=>dark.Checked=prefs.DarkTheme;if(PortableSetup.Enabled)Item(settings,"免安装版设置…",Keys.None,()=>PortableSetup.ShowOptions(this));
            var h=Menu("帮助(&H)");Item(h,"自查手册",Keys.F1,ShowHandbook);Item(h,"检查更新…",Keys.None,CheckForUpdates);Item(h,"关于 Mini C++",Keys.None,()=>MessageBox.Show(this,"Mini C++ "+Program.DisplayVersion+"\n单文件 C++ 竞赛编辑器\n"+(bin??"尚未配置工具链"),"关于 Mini C++",MessageBoxButtons.OK,MessageBoxIcon.Information));
        }
        void MakeTools(){Action<string,string,Action> add=(im,hint,a)=>tools.Items.Add(Ui.Button(im,hint,a));Action sep=()=>tools.Items.Add(new ToolStripSeparator());add("file-plus-2","新建源文件 · Ctrl+N",NewDocument);add("folder-open","打开 · Ctrl+O",OpenChooser);add("save","保存 · Ctrl+S",()=>Save(current,false,false));sep();add("undo-2","撤销 · Ctrl+Z",()=>EditAction(x=>x.Undo()));add("redo-2","重做 · Ctrl+Y",()=>EditAction(x=>x.Redo()));add("search","查找 · Ctrl+F",()=>Find(false));add("replace","替换 · Ctrl+H",()=>Find(true));sep();add("compile","编译 · F9",()=>StartBuild(false,false,false));add("run","运行 · F10",RunOnly);add("compile-and-run","编译并运行 · F11",()=>StartBuild(true,false,false));add("rebuild","全部重新编译 · F12",()=>StartBuild(false,true,false));sep();add("bug","开始调试 / 继续 · F5",StartOrContinue);add("square","停止 · Shift+F5",Stop);
            sep();add("book-open","自查手册 · F1",ShowHandbook);
            optimize.Alignment=ToolStripItemAlignment.Right;optimize.ToolTipText="O2 编译优化";optimize.CheckedChanged+=(s,e)=>{optimize.AccessibleDescription=optimize.Checked?"已开启":"已关闭";if(!sync&&current!=null){current.O2=optimize.Checked;prefs.O2=current.O2;prefs.Save();}};tools.Items.Add(optimize);
            language.Name="build-standard";language.DisplayStyle=ToolStripItemDisplayStyle.Text;language.AutoSize=false;language.Alignment=ToolStripItemAlignment.Right;language.AccessibleName=language.ToolTipText="C++ 语言标准";
            foreach(string st in Compiler.Standards){var it=new ToolStripMenuItem("C++"+st){Tag=st};it.Click+=(s,e)=>{if(current==null)return;current.Standard=prefs.Standard=(string)it.Tag;ShowStandard(current.Standard);prefs.Save();};language.DropDownItems.Add(it);}tools.Items.Add(language);
        }
        void ShowStandard(string st){language.Text="C++"+st;foreach(ToolStripMenuItem it in language.DropDownItems)it.Checked=(string)it.Tag==st;}
        void MakeOutput(){string[] titles={"运行输出","编译日志","问题"};for(int i=0;i<3;i++){int n=i;views[i]=new ToolStripButton(titles[i]);views[i].Click+=(s,e)=>View(n);outputTabs.Items.Add(views[i]);}outputTabs.Height=30;SetupIssues();
            output.Controls.Add(issues);output.Controls.Add(log);output.Controls.Add(transcript);View(0);}
        static void ConfigureList(ListView l,string[] cols,int[] widths){l.Dock=DockStyle.Fill;l.View=System.Windows.Forms.View.Details;l.FullRowSelect=true;l.GridLines=false;l.HideSelection=false;l.MultiSelect=false;l.BorderStyle=BorderStyle.None;for(int i=0;i<cols.Length;i++)l.Columns.Add(cols[i],widths[i]);}
        void View(int index){selectedView=index;var controls=new Control[]{transcript,log,issues};for(int i=0;i<3;i++){views[i].Checked=i==index;controls[i].Visible=i==index;}controls[index].BringToFront();RefreshStatus();}
        void EditAction(Action<Scintilla> a){if(current!=null){current.Edit.Focus();a(current.Edit);}}
        void Indent(int mode){if(current!=null)current.Reindent(mode);}
        HandbookDialog handbook;
        void ShowHandbook(){
            if(handbook==null||handbook.IsDisposed){
                handbook=new HandbookDialog();
                handbook.Show(this);
            }
            handbook.FocusSearch();
        }
        void Find(bool replace){if(current==null)return;if(finder!=null&&!finder.IsDisposed)finder.Close();finder=new FindDialog(()=>current,replace,current.Edit.SelectedText);Theme.Dialog(finder);finder.Show(this);Theme.CaptionTheme(finder,prefs.DarkTheme);}
        void ChooseBin(){if(owner!=null){Say("请先结束当前任务");return;}using(var f=new FolderBrowserDialog{Description="选择包含 g++.exe 和 gdb.exe 的 bin 目录",SelectedPath=bin??""})if(f.ShowDialog(this)==DialogResult.OK){var choice=f.SelectedPath;if(!File.Exists(Path.Combine(choice,"g++.exe"))){Error("该目录中没有 g++.exe。");return;}bin=prefs.Bin=choice;prefs.Save();Say("工具链："+bin);}}
        void NewDocument(){var used=new HashSet<int>(docs.Where(d=>d.FullPath==null).Select(d=>d.Slot));int n=1;while(used.Contains(n))n++;int caret;string template=TemplateSettings.Expand(TemplateSettings.Load().Initial,"\r\n",out caret);Insert(new SourceDocument(template,n));current.Edit.SetEmptySelection(caret);}
        void OpenChooser(){using(var d=new OpenFileDialog{Title="打开源文件",Filter="C++ 源文件|*.cpp;*.cc;*.cxx;*.h;*.hpp|所有文件|*.*",Multiselect=true})if(d.ShowDialog(this)==DialogResult.OK)foreach(var p in d.FileNames)OpenPath(p);}
        SourceDocument OpenPath(string path){try{path=Path.GetFullPath(path);var existing=docs.FirstOrDefault(d=>string.Equals(d.FullPath,path,StringComparison.OrdinalIgnoreCase));if(existing!=null){Activate(existing);return existing;}Encoding enc;string text=FileCodec.Read(path,out enc);var doc=new SourceDocument(text,0){FullPath=path,Encoding=enc,LastWrite=File.GetLastWriteTimeUtc(path)};Insert(doc);return doc;}catch(Exception ex){Error(ex.Message);return null;}}
        void Insert(SourceDocument d){d.Standard=current==null?prefs.Standard:current.Standard;d.O2=current==null?prefs.O2:current.O2;int index=current==null?docs.Count:docs.IndexOf(current)+1;docs.Insert(index,d);editors.Controls.Add(d.Surface);SizeEditor(d);d.Edit.ZoomChanged+=(s,e)=>EditorZoomChanged(d);d.Changed+=()=>{if(!closing){UpdateTab(d);if(d==current)RefreshStatus();}};d.CursorChanged+=()=>{if(d==current&&!closing)CursorStatus();};d.BreakpointChanged+=(line,on)=>Breakpoint(d,line,on);d.VariableTip=name=>VariableValue(d,name);Activate(d);}
        void Activate(SourceDocument d) {
            if (d == null) return;
            current = d;
            d.ApplyTheme(Theme.Current);
            foreach (var doc in docs) doc.Surface.Visible = doc == d;
            d.Surface.BringToFront();
            d.Edit.Focus();
            sync = true;
            ShowStandard(d.Standard);
            optimize.Checked = d.O2;
            sync = false;
            if (tabs.Items.Count != docs.Count + 1 ||
                !tabs.Items.OfType<DocumentTab>().Select(tab => tab.Tag).SequenceEqual(docs))
                DrawTabs();
            else
                foreach (var tab in tabs.Items.OfType<DocumentTab>()) tab.Checked = tab.Tag == d;
            RefreshDoc();
        }
        void DrawTabs() {
            tabs.SuspendLayout();
            try {
                var old = tabs.Items.Cast<ToolStripItem>().ToArray();
                tabs.Items.Clear();
                foreach (var item in old) item.Dispose();
                foreach (var doc in docs) {
                    var tab = new DocumentTab(doc, () => CloseDoc(doc)) {
                        Text = TabName(doc), Checked = doc == current
                    };
                    tab.SetMetrics(displayDpi);
                    tab.Click += (s, e) => Activate(doc);
                    tabs.Items.Add(tab);
                }
                var plus = Ui.Button("plus", "新建源文件 · Ctrl+N", NewDocument);
                plus.Overflow = ToolStripItemOverflow.Never;
                tabs.Items.Add(plus);
                SizeIconButtons(tabs, 32, 28);
            } finally { tabs.ResumeLayout(); }
        }
        string TabName(SourceDocument d){return d.Name.Replace("&","&&")+(d.Edit.Modified?"  •":"");}
        void UpdateTab(SourceDocument d){foreach(ToolStripItem t in tabs.Items)if(t.Tag==d)t.Text=TabName(d);}
        bool Save(SourceDocument d,bool asNew,bool forBuild){if(d==null)return false;if(d==owner){Say("请先结束当前任务");return false;}string dest=d.FullPath;bool ask=dest==null||asNew;if(!ask&&forBuild&&!d.Edit.Modified&&File.Exists(dest))return true;
            if(ask)using(var s=new SaveFileDialog{Title=forBuild?"编译前保存源文件":"保存源文件",Filter="C++ 源文件 (*.cpp)|*.cpp|所有文件|*.*",FileName=dest==null?d.Name+".cpp":Path.GetFileName(dest),DefaultExt="cpp",AddExtension=true,OverwritePrompt=true,InitialDirectory=dest==null?Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments):Path.GetDirectoryName(dest)}){if(s.ShowDialog(this)!=DialogResult.OK){d.Status=forBuild?"已取消，未开始编译":"已取消保存";RefreshStatus();return false;}dest=s.FileName;}
            return WriteDocument(d,dest);}
        bool WriteDocument(SourceDocument d,string dest){try{dest=Path.GetFullPath(dest);if(docs.Any(other=>other!=d&&string.Equals(other.FullPath,dest,StringComparison.OrdinalIgnoreCase))){Error("文件已经在另一个标签中打开。");return false;}if(dest==d.FullPath&&File.Exists(dest)&&File.GetLastWriteTimeUtc(dest)!=d.LastWrite&&MessageBox.Show(this,"文件已被其他程序修改。覆盖磁盘上的版本？","文件已更改",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes)return false;
                FileCodec.Write(dest,d.Edit.Text,d.Encoding);if(!string.Equals(dest,d.FullPath,StringComparison.OrdinalIgnoreCase)){d.SetRecord(null);d.LogText="";d.Problems.Clear();d.ClearErrorLines();d.BuildFailed=false;d.BuiltSource=null;}d.FullPath=dest;d.Slot=0;d.LastWrite=File.GetLastWriteTimeUtc(dest);d.Edit.SetSavePoint();d.Status="已保存";DrawTabs();RefreshDoc();return true;}catch(Exception ex){Error("保存失败："+ex.Message);return false;}}
        bool CanClose(SourceDocument d){if(!d.Edit.Modified)return true;Activate(d);var r=MessageBox.Show(this,"保存对「"+d.Name+"」的修改？","关闭源文件",MessageBoxButtons.YesNoCancel,MessageBoxIcon.Question);return r==DialogResult.No||r==DialogResult.Yes&&Save(d,false,false);}
        void CloseDoc(SourceDocument d) {
            if (d == null) return;
            if (owner == d) { Say("请先停止当前任务"); return; }
            var active = current;
            if (!CanClose(d)) {
                if (active != current) Activate(active);
                return;
            }
            int at = docs.IndexOf(d);
            docs.RemoveAt(at);
            editors.Controls.Remove(d.Surface);
            current = null;
            d.Dispose();
            if (docs.Count == 0) NewDocument();
            else Activate(active == d ? docs[Math.Min(at, docs.Count - 1)] : active);
        }
        void RefreshDoc(){if(current==null)return;log.Text=current.LogText;transcript.Bind(current.Record);RenderIssues(current.Problems);views[2].Text="问题"+(current.Problems.Count>0?" ("+current.Problems.Count+")":"");RefreshStatus();}
        void RefreshStatus(){if(current==null)return;Text=current.Name+(current.Edit.Modified?" *":"")+" - Mini C++";var record=current.Record;
            status.Text=current.Status+(current.FullPath==null?"  ·  未保存":"")+(selectedView==0&&record!=null&&record.ExitCode.HasValue?"  ·  退出码 "+record.ExitCode.Value:"");
            encoding.Text=(current.Encoding.CodePage==65001?"UTF-8":current.Encoding.WebName)+"  "+current.Edit.EolMode.ToString().ToUpperInvariant();CursorStatus();}
        void CursorStatus(){if(current==null)return;var e=current.Edit;position.Text="行 "+(e.CurrentLine+1)+"，列 "+(e.GetColumn(e.CurrentPosition)+1);}
        void Say(string text){if(current!=null){current.Status=text;RefreshStatus();}}
        void Error(string text){if(!closing)MessageBox.Show(this,text,"Mini C++",MessageBoxButtons.OK,MessageBoxIcon.Warning);}
        void JumpIssue(bool hint){int index=issueStarts.BinarySearch(issues.SelectionStart);if(index<0)index=~index-1;if(index<0||shownIssues==null||index>=shownIssues.Count)return;var d=shownIssues[index];if(d.Line<1||!File.Exists(d.File))return;var doc=OpenPath(d.File);if(doc!=null){doc.Location(hint&&d.HintLine>0?d.HintLine:d.Line,hint&&d.HintColumn>0?d.HintColumn:d.Column);doc.Edit.Focus();}}
        protected override bool ProcessCmdKey(ref Message msg,Keys key){if(transcript.ContainsFocus&&transcript.HandleTextKey(key))return true;if(current!=null&&current.Edit.ContainsFocus){if(key==(Keys.Control|Keys.Tab)){Indent(0);return true;}if(key==Keys.Tab||key==(Keys.Shift|Keys.Tab)){Indent(key==Keys.Tab?1:-1);return true;}}return base.ProcessCmdKey(ref msg,key);}
        void OnClosing(object sender,FormClosingEventArgs e){if(owner!=null){if(MessageBox.Show(this,"结束当前任务并退出？","Mini C++",MessageBoxButtons.YesNo)!=DialogResult.Yes){e.Cancel=true;return;}Stop();}foreach(var d in docs.ToArray())if(!CanClose(d)){e.Cancel=true;return;}if(!StartPendingUpdate()){e.Cancel=true;return;}closing=true;sampler.Stop();if(jobToken!=null)jobToken.Cancel();if(debug!=null)debug.Dispose();prefs.Save();}
        protected override void Dispose(bool disposing){if(disposing){sampler.Dispose();themeTimer.Dispose();foreach(var d in docs)d.SetRecord(null);}base.Dispose(disposing);}
    }
}
