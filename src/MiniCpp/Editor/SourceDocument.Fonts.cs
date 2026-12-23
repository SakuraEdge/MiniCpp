using System;
using System.Text.RegularExpressions;
using ScintillaNET;

namespace MiniCpp {
    internal sealed partial class SourceDocument {
        // The C++ lexer uses the low six bits for the token and bit 6 for inactive code.
        const int ChineseStyle = 128;
        static readonly Regex Chinese = new Regex(@"[\u2e80-\u303f\u31c0-\u31ef\u3400-\u9fff\uf900-\ufaff\uff01-\uff60]+", RegexOptions.Compiled);
        string codeFamily, chineseFamily;
        bool scanFonts;

        void SetupMixedFonts() {
            ApplyFontFamilies();
            Edit.TextChanged += (s, e) => { if (!stylingFonts) scanFonts = true; };
            Edit.UpdateUI += (s, e) => { if (!stylingFonts && (e.Change & (UpdateChange.Content | UpdateChange.VScroll)) != 0) scanFonts = true; };
            Edit.SizeChanged += (s, e) => scanFonts = true;
            Edit.Painted += (s, e) => {
                if (!scanFonts || !Edit.Visible) return;
                scanFonts = false;
                StyleVisibleChinese();
            };
        }

        void ApplyFontFamilies() {
            if (codeFamily == FontSettings.CodeFamily && chineseFamily == FontSettings.UiFamily) return;
            codeFamily = FontSettings.CodeFamily;
            chineseFamily = FontSettings.UiFamily;
            for (int i = 0; i < Edit.Styles.Count; i++)
                Edit.Styles[i].Font = (i & ChineseStyle) != 0 ? chineseFamily : codeFamily;
            // A comment is a complete natural-language span. Keep it in the UI font
            // from its first character instead of waiting for a Chinese character to
            // be typed before applying a mixed style to the visible text.
            foreach (int i in new[] {
                Style.Cpp.Comment, Style.Cpp.CommentLine, Style.Cpp.CommentDoc,
                Style.Cpp.CommentLineDoc, Style.Cpp.CommentDocKeyword,
                Style.Cpp.CommentDocKeywordError, Style.Cpp.PreprocessorComment,
                Style.Cpp.PreprocessorCommentDoc
            }) Edit.Styles[i].Font = chineseFamily;
            Edit.Styles[ChineseStyle | Style.Cpp.Word].Bold = true;
            SyncChineseColors();
            scanFonts = true;
        }

        void SyncChineseColors() {
            for (int i = 0; i <= Style.Cpp.EscapeSequence; i++) {
                var source = Edit.Styles[i];
                var chinese = Edit.Styles[ChineseStyle | i];
                chinese.ForeColor = source.ForeColor;
                chinese.BackColor = source.BackColor;
            }
        }

        bool stylingFonts;
        static bool IsCommentStyle(int style) {
            return style == Style.Cpp.Comment || style == Style.Cpp.CommentLine ||
                style == Style.Cpp.CommentDoc || style == Style.Cpp.CommentLineDoc ||
                style == Style.Cpp.CommentDocKeyword || style == Style.Cpp.CommentDocKeywordError ||
                style == Style.Cpp.PreprocessorComment || style == Style.Cpp.PreprocessorCommentDoc;
        }

        void StyleVisibleChinese() {
            if (codeFamily == chineseFamily || stylingFonts || !Edit.IsHandleCreated || Edit.IsDisposed) return;
            int first = Edit.DocLineFromVisible(Edit.FirstVisibleLine);
            if (first < 0 || first >= Edit.Lines.Count) return;
            int last = Math.Min(Edit.Lines.Count - 1, first + Edit.LinesOnScreen + 1);
            int start = Edit.Lines[first].Position, styled = Edit.GetEndStyled();
            int end = Math.Min(styled, Edit.Lines[last].EndPosition);
            if (end <= start) return;

            bool changed = false;
            stylingFonts = true;
            try {
                foreach (Match run in Chinese.Matches(Edit.GetTextRange(start, end - start))) {
                    int position = start + run.Index;
                    int style = Edit.GetStyleAt(position);
                    // Comment styles already use the global UI font for the whole
                    // span; only mixed-language literals and identifiers need a
                    // character-level style overlay.
                    if ((style & ChineseStyle) != 0 || IsCommentStyle(style & 63)) continue;
                    changed = true;
                    Edit.StartStyling(position);
                    Edit.SetStyling(run.Length, ChineseStyle | style);
                }
            } finally {
                if (changed) Edit.StartStyling(styled);
                stylingFonts = false;
            }
        }
    }
}
