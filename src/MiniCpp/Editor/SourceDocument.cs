using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using ScintillaNET;

namespace MiniCpp {
    internal sealed partial class SourceDocument:IDisposable {
        public const string Template="#include <iostream>\r\nusing namespace std;\r\n\r\nint main() {\r\n    \r\n    return 0;\r\n}\r\n";
        public readonly Scintilla Edit=new PairedEditor();public readonly Panel Surface=new Panel{Dock=DockStyle.Fill};public readonly LineGutter Gutter; public string FullPath, Standard="14", LogText="";public int Slot;public bool O2,BuildFailed;public DateTime LastWrite;public Encoding Encoding=Native.Utf8;public InputMode IO=InputMode.Auto;
        public RunRecord Record {get;private set;}
        public void SetRecord(RunRecord value){var old=Record;Record=value;if(old!=null&&old!=value)old.Dispose();}
        public List<Diagnostic> Problems=new List<Diagnostic>();public string Status="就绪",BuiltSource;
        public event Action Changed,CursorChanged;public event Action<int,bool> BreakpointChanged;public Func<string,string> VariableTip;
        public string Name {get{return FullPath==null?"未命名"+Slot:Path.GetFileName(FullPath);}}
        public SourceDocument(string text,int slot){Slot=slot;var e=Edit;e.Dock=DockStyle.Fill;e.BorderStyle=BorderStyle.None;e.Lexer=Lexer.Cpp;e.UseTabs=false;e.TabWidth=4;e.IndentWidth=4;e.IndentationGuides=IndentView.LookBoth;
            e.StyleResetDefault();e.Styles[Style.Default].Font=FontSettings.CodeFamily;e.Styles[Style.Default].Size=11;e.Styles[Style.Default].ForeColor=Color.FromArgb(37,37,37);e.Styles[Style.Default].BackColor=Color.White;e.StyleClearAll();
            foreach(int i in new[]{Style.Cpp.Comment,Style.Cpp.CommentDoc,Style.Cpp.CommentLine,Style.Cpp.CommentLineDoc})e.Styles[i].ForeColor=Color.FromArgb(102,110,105);
            e.Styles[Style.Cpp.Word].ForeColor=Color.FromArgb(30,30,30);e.Styles[Style.Cpp.Word].Bold=true;e.Styles[Style.Cpp.Word2].ForeColor=e.Styles[Style.Default].ForeColor;
            e.Styles[Style.Cpp.Preprocessor].ForeColor=Color.FromArgb(18,112,46);e.Styles[Style.Cpp.Operator].ForeColor=Color.FromArgb(192,45,48);
            e.Styles[Style.Cpp.String].ForeColor=e.Styles[Style.Cpp.Character].ForeColor=Color.FromArgb(55,91,111);e.Styles[Style.Cpp.Number].ForeColor=Color.FromArgb(130,86,34);
            e.Styles[Style.LineNumber].ForeColor=Color.DimGray;e.Styles[Style.LineNumber].BackColor=Color.FromArgb(249,249,249);
            e.SetKeywords(0,"alignas alignof and and_eq asm auto bitand bitor bool break case catch char char16_t char32_t class compl const constexpr const_cast continue decltype default delete do double dynamic_cast else enum explicit export extern false float for friend goto if inline int long mutable namespace new noexcept not not_eq nullptr operator or or_eq private protected public register reinterpret_cast return short signed sizeof static static_assert static_cast struct switch template this thread_local throw true try typedef typeid typename union unsigned using virtual void volatile wchar_t while xor xor_eq");
            e.SetProperty("lexer.cpp.track.preprocessor","0");e.SetProperty("styling.within.preprocessor","0");e.SetSelectionBackColor(true,Color.FromArgb(210,225,238));
            for(int i=0;i<e.Margins.Count;i++)e.Margins[i].Width=0;
            Marker(0,MarkerSymbol.Empty,Color.Empty);Marker(1,MarkerSymbol.Empty,Color.Empty);Marker(2,MarkerSymbol.Background,Color.FromArgb(255,244,217));
            Marker(ErrorMarker,MarkerSymbol.Background,Theme.Current.ErrorLine);
            Gutter=new LineGutter(e,ToggleBreak);Surface.Controls.Add(e);Surface.Controls.Add(Gutter);
            SetupMixedFonts();
            e.TextChanged+=(s,a)=>ClearErrorLines();
            e.MouseDwellTime=350;
            e.DwellStart+=delegate(object s,DwellEventArgs a){if(a.Position<0||VariableTip==null)return;int lo=e.WordStartPosition(a.Position,true),hi=e.WordEndPosition(a.Position,true);if(lo>=hi||a.Position>=hi)return;string val=VariableTip(e.GetTextRange(lo,hi-lo));if(!string.IsNullOrEmpty(val))e.CallTipShow(lo,val);};e.DwellEnd+=(s,a)=>e.CallTipCancel();
            e.EolMode=text.Contains("\r\n")?Eol.CrLf:text.Contains("\n")?Eol.Lf:Eol.CrLf;e.Text=text;e.EmptyUndoBuffer();e.SetSavePoint();if(slot>0)e.GotoPosition(e.Lines[Math.Min(3,e.Lines.Count-1)].EndPosition);
            e.SavePointLeft+=(s,a)=>{if(Changed!=null)Changed();};e.SavePointReached+=(s,a)=>{if(Changed!=null)Changed();};e.UpdateUI+=(s,a)=>{if(CursorChanged!=null)CursorChanged();};
            e.InsertCheck+=delegate(object s,InsertCheckEventArgs a){if(formatting||a.Text!="\n"&&a.Text!="\r"&&a.Text!="\r\n")return;int n=e.LineFromPosition(a.Position),lo=e.Lines[n].Position;string left=e.GetTextRange(lo,a.Position-lo);int spaces=Indent(left);if(left.TrimEnd().EndsWith("{")&&IsCode(Math.Max(lo,a.Position-1)))spaces+=4;a.Text+=new string(' ',Math.Min(2048,spaces));};
        }
        float editorPoints = -1;
        internal const int ErrorMarker=3;
        bool hasErrorLines;
        public void ClearErrorLines(){if(!hasErrorLines)return;hasErrorLines=false;Edit.MarkerDeleteAll(ErrorMarker);Gutter.Invalidate();}
        public void MarkCompileErrors(IEnumerable<Diagnostic> diagnostics){
            ClearErrorLines();if(FullPath==null)return;
            var seen=new HashSet<int>();foreach(var d in diagnostics){
                if(d.Line<=0||(d.Severity!="error"&&d.Severity!="fatal error")||!string.Equals(d.File,FullPath,StringComparison.OrdinalIgnoreCase))continue;
                int n=d.HintLine>0&&d.HintLine<=Edit.Lines.Count?d.HintLine:d.Line;
                if(n<=Edit.Lines.Count&&seen.Add(n)){Edit.Lines[n-1].MarkerAdd(ErrorMarker);hasErrorLines=true;}
            }if(hasErrorLines)Gutter.Invalidate();
        }
        public void ApplyDisplay(int dpi, int points) {
            if (Edit.Zoom != 0) Edit.Zoom = 0;
            ApplyFontFamilies();
            float scaled = FontSettings.DisplayPoints(points, dpi);
            if (editorPoints != scaled) {
                for (int i = 0; i < Edit.Styles.Count; i++) Edit.Styles[i].SizeF = scaled;
                editorPoints = scaled;
            }
            Edit.CaretWidth = Math.Max(2, Math.Min(3, (2 * dpi + 48) / 96));
            Gutter.SetMetrics(dpi, points);
        }
        static int Indent(string s){int k=0;foreach(char c in s){if(c==' ')k++;else if(c=='\t')k+=4-k%4;else break;}return k;}
        bool IsCode(int p){int v=Edit.GetStyleAt(p)&63;return v!=1&&v!=2&&v!=3&&v!=6&&v!=7&&v!=12&&v!=13&&v!=15&&v!=17&&v!=18&&v!=20;}
        void Marker(int n,MarkerSymbol sym,Color c){Edit.Markers[n].Symbol=sym;Edit.Markers[n].SetBackColor(c);Edit.Markers[n].SetForeColor(c);}
        public void ToggleBreak(int line){if(line<0||line>=Edit.Lines.Count)return;bool enable=(Edit.Lines[line].MarkerGet()&1)==0;if(enable)Edit.Lines[line].MarkerAdd(0);else Edit.Lines[line].MarkerDelete(0);Gutter.Invalidate();if(BreakpointChanged!=null)BreakpointChanged(line+1,enable);}
        public IEnumerable<int> Breakpoints(){for(int i=0;i<Edit.Lines.Count;i++)if((Edit.Lines[i].MarkerGet()&1)!=0)yield return i+1;}
        public void Location(int oneBased,int col){if(oneBased<1||oneBased>Edit.Lines.Count)return;var l=Edit.Lines[oneBased-1];l.EnsureVisible();Edit.GotoPosition(Math.Min(l.EndPosition,l.Position+Math.Max(0,col-1)));Edit.ScrollCaret();}
        public void Execution(int line){Edit.MarkerDeleteAll(1);Edit.MarkerDeleteAll(2);if(line>0&&line<=Edit.Lines.Count){Edit.Lines[line-1].MarkerAdd(1);Edit.Lines[line-1].MarkerAdd(2);Location(line,1);}}
        bool formatting;
        public void Reindent(int mode) {
            var e = Edit;
            if (e.ReadOnly) return;
            int start = e.SelectionStart, end = e.SelectionEnd;
            if (mode == 1 && start == end) {
                e.ReplaceSelection(new string(' ', 4 - e.GetColumn(start) % 4));
                return;
            }
            int first = e.LineFromPosition(start), last = e.LineFromPosition(end);
            if (last > first && e.Lines[last].Position == end) last--;
            int column = e.GetColumn(start);
            formatting = true;
            e.BeginUndoAction();
            try {
                if (mode == 0) {
                    CppLayout.Format(e);
                    return;
                }
                for (int n = first; n <= last; n++) {
                    var line = e.Lines[n];
                    int previous = line.Indentation;
                    line.Indentation = Math.Min(2048, Math.Max(0, previous + 4 * mode));
                    if (n == first) column = Math.Max(0, column + line.Indentation - previous);
                }
                if (start != end)
                    e.SetSel(e.Lines[first].Position, last + 1 < e.Lines.Count ? e.Lines[last + 1].Position : e.TextLength);
                else
                    e.GotoPosition(Math.Min(e.Lines[first].EndPosition, e.Lines[first].Position + column));
            } finally {
                e.EndUndoAction();
                formatting = false;
            }
        }
        public void Dispose(){SetRecord(null);Surface.Dispose();}
    }
}
