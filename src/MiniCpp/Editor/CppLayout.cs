using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using ScintillaNET;

namespace MiniCpp {
    // Keep all non-whitespace text in place so markers, literals and undo history survive formatting.
    internal sealed class CppLayout {
        static readonly Regex Include = new Regex(
            @"\G[ \t]*#[ \t]*include(?:_next)?[ \t]*(?:<[^>\r\n]+>|""[^""\r\n]+"")(?<gap>[ \t]*)(?=[^\s/\\])");
        readonly Scintilla editor;
        readonly int start;
        int end;
        readonly string newline;
        readonly List<Gap> edits = new List<Gap>();
        readonly Stack<int> blocks = new Stack<int>();
        int indent, nestedLoops, outerLoopBlock, parentheses, brackets, initializer;
        bool forHeader, afterFor, declaration;
        string previous = "";

        struct Gap {
            internal int Start, End;
            internal string Text;
        }

        CppLayout(Scintilla editor) {
            this.editor = editor;
            start = editor.SelectionStart;
            end = editor.SelectionEnd;
            newline = editor.EolMode == Eol.CrLf ? "\r\n" : editor.EolMode == Eol.Cr ? "\r" : "\n";
        }

        internal static void Format(Scintilla editor) {
            const int SciSelectionIsRectangle = 2372;
            if (editor.Selections.Count != 1 ||
                editor.DirectMessage(SciSelectionIsRectangle, IntPtr.Zero, IntPtr.Zero) != IntPtr.Zero) return;
            var layout = new CppLayout(editor);
            bool reverse = editor.CurrentPosition == layout.start;
            editor.Colorize(0, editor.TextLength);
            if (layout.start == layout.end) {
                layout.IndentCurrentLine();
                return;
            }
            layout.SeparateHeaders();
            layout.Measure(editor.Text, false);
            layout.Apply();
            if (reverse) editor.SetSel(layout.end, layout.start);
            else editor.SetSel(layout.start, layout.end);
        }

        void IndentCurrentLine() {
            var line = editor.Lines[editor.CurrentLine];
            int offset = editor.GetColumn(start) - line.Indentation;
            end = line.Position;
            Measure(editor.Text, true);
            string trimmed = line.Text.TrimStart();
            int level = indent + nestedLoops;
            if (trimmed.StartsWith("}")) level = blocks.Count == 0 ? 0 : blocks.Peek();
            else if (afterFor && !trimmed.StartsWith("{")) level++;
            line.Indentation = trimmed.Length == 0 || trimmed.StartsWith("#") ? 0 : Spaces(level).Length;
            editor.GotoPosition(Math.Min(line.EndPosition, line.Position + Math.Max(0, line.Indentation + offset)));
        }

        // The lexer treats the whole physical line after #include as a directive. Split
        // pasted headers first so the rest is lexed as C++, including strings and comments.
        void SeparateHeaders() {
            string text = editor.Text;
            int last = editor.LineFromPosition(end);
            for (int line = editor.LineFromPosition(start); line <= last; line++) {
                int position = editor.Lines[line].Position;
                var match = Include.Match(text, position);
                if (!match.Success || (editor.GetStyleAt(text.IndexOf('#', position)) & 63) != Style.Cpp.Preprocessor) continue;
                while (match.Success && match.Index >= start && match.Index + match.Length < end) {
                    var gap = match.Groups["gap"];
                    edits.Add(new Gap { Start = gap.Index, End = gap.Index + gap.Length, Text = newline });
                    match = match.NextMatch();
                }
            }
            if (edits.Count == 0) return;
            Apply();
            editor.Colorize(0, editor.TextLength);
        }

        static bool IsComment(int style) {
            return style == Style.Cpp.Comment || style == Style.Cpp.CommentLine ||
                style == Style.Cpp.CommentDoc || style == Style.Cpp.CommentLineDoc ||
                style == Style.Cpp.CommentDocKeyword || style == Style.Cpp.CommentDocKeywordError ||
                style == Style.Cpp.PreprocessorComment || style == Style.Cpp.PreprocessorCommentDoc;
        }

        // Scintilla's offsets are UTF-8 bytes. Walk once instead of converting every
        // position from the beginning of a long line containing Chinese text.
        byte[] Styles(string text) {
            const int SciGetStyleAt = 2010;
            var styles = new byte[text.Length];
            int offset = 0;
            for (int i = 0; i < text.Length; i++) {
                int style = editor.DirectMessage(SciGetStyleAt, (IntPtr)offset, IntPtr.Zero).ToInt32() & 63;
                styles[i] = (byte)style;
                if (text[i] < 128) offset++;
                else if (char.IsSurrogatePair(text, i)) {
                    styles[++i] = (byte)style;
                    offset += 4;
                } else offset += text[i] < 0x800 ? 2 : 3;
            }
            return styles;
        }

        void Measure(string text, bool indentOnly) {
            var styles = Styles(text);
            int lastEnd = 0;
            bool commentBefore = false;
            for (int pos = 0; pos < end;) {
                if (char.IsWhiteSpace(text[pos])) { pos++; continue; }
                int first = pos, style = styles[pos];
                pos++;
                if (style != Style.Cpp.Operator) {
                    while (pos < text.Length && styles[pos] == style) pos++;
                }
                string token = text.Substring(first, pos - first);
                bool comment = IsComment(style);
                bool directive = style == Style.Cpp.Preprocessor;
                bool opaque = comment || directive;
                bool atStatement = parentheses == 0 && brackets == 0 && initializer == 0;
                if (atStatement && !opaque && token == "}") {
                    indent = blocks.Count == 0 ? 0 : blocks.Pop();
                    if (blocks.Count < outerLoopBlock) outerLoopBlock = 0;
                    nestedLoops = 0;
                }
                if (atStatement && afterFor && token != "{" && !opaque &&
                    (token == "for" || nestedLoops > 0 || outerLoopBlock > 0 || commentBefore)) nestedLoops++;
                if (!indentOnly && atStatement && pos <= end)
                    SpaceBefore(text, lastEnd, first, token, comment, directive, commentBefore);
                if (!opaque) {
                    bool inInitializer = initializer > 0;
                    Advance(token);
                    previous = inInitializer && token == "}" ? "" : token;
                }
                lastEnd = pos;
                commentBefore = opaque;
            }
        }

        void Advance(string token) {
            bool loopBlock = afterFor && token == "{";
            afterFor = false;
            if (token == "(") {
                if (parentheses == 0) forHeader = previous == "for";
                parentheses++;
            } else if (token == ")" && parentheses > 0) {
                parentheses--;
                afterFor = parentheses == 0 && forHeader;
            } else if (token == "[") brackets++;
            else if (token == "]" && brackets > 0) brackets--;
            if (parentheses != 0 || brackets != 0) return;

            if (initializer > 0) {
                if (token == "{") initializer++;
                if (token == "}") initializer--;
                return;
            }
            if (token == "struct" || token == "class" || token == "enum" || token == "namespace")
                declaration = true;
            if (token == "{") {
                if (!IsBlock()) { initializer++; return; }
                blocks.Push(indent);
                if (loopBlock && outerLoopBlock == 0) outerLoopBlock = blocks.Count;
                indent += nestedLoops + 1;
            } else if (token != ";") return;
            nestedLoops = 0;
            declaration = false;
        }

        bool IsBlock() {
            return declaration || previous == "" || previous == ")" || previous == "]" ||
                previous == "else" || previous == "do" || previous == "try" ||
                previous == "const" || previous == "noexcept" || previous == "{" ||
                previous == "}" || previous == ";" || previous == ":";
        }

        static string Spaces(int level) {
            return new string(' ', 4 * Math.Max(0, Math.Min(level, 512)));
        }

        void SpaceBefore(string text, int left, int right, string token, bool comment, bool directive, bool commentBefore) {
            int lineStart = right;
            while (lineStart > left && (text[lineStart - 1] == ' ' || text[lineStart - 1] == '\t')) lineStart--;
            bool onNewLine = lineStart > left;
            if (onNewLine && (text[lineStart - 1] != '\r' && text[lineStart - 1] != '\n')) return;
            int breakStart = lineStart;
            if (onNewLine) {
                breakStart--;
                if (text[breakStart] == '\n' && breakStart > 0 && text[breakStart - 1] == '\r') breakStart--;
                if (breakStart > 0 && text[breakStart - 1] == '\\') return;
            }

            bool loopBody = afterFor && !comment && !directive && token != "{";
            bool inline = loopBody && nestedLoops == 0 && !commentBefore;
            bool split = previous == ";" || previous == "{" || token == "}" ||
                (previous == "}" && token != ";" && token != "," && token != ")" && token != "else" &&
                 token != "while" && token != "catch" && token != "(") || (loopBody && !inline);
            string replacement;
            if (inline && left >= start && (!onNewLine ||
                text.Substring(left, breakStart - left).Trim(' ', '\t').Length == 0))
                replacement = token == ";" ? "" : " ";
            else if (onNewLine || left == 0) {
                left = lineStart;
                replacement = directive ? "" : Spaces(indent + nestedLoops);
            } else if (comment || directive || left <= start) return;
            else if (split) replacement = newline + Spaces(indent + nestedLoops);
            else if (token == "{" && IsBlock()) replacement = " ";
            else return;
            if (left < start || (right - left == replacement.Length &&
                string.CompareOrdinal(text, left, replacement, 0, replacement.Length) == 0)) return;
            edits.Add(new Gap { Start = left, End = right, Text = replacement });
        }

        void Apply() {
            for (int i = edits.Count - 1; i >= 0; i--) {
                var edit = edits[i];
                editor.TargetStart = edit.Start;
                editor.TargetEnd = edit.End;
                editor.ReplaceTarget(edit.Text);
                end += edit.Text.Length - (edit.End - edit.Start);
            }
            edits.Clear();
        }
    }
}
