using System;
using System.Text.RegularExpressions;
using ScintillaNET;

namespace MiniCpp {
    internal sealed partial class SourceDocument {
        // The C++ lexer uses the low six bits for the token and bit 6 for inactive code.
        const int ChineseStyle = 128;
        static readonly Regex Chinese = new Regex(@"[\u2e80-\u303f\u31c0-\u31ef\u3400-\u9fff\uf900-\ufaff\uff01-\uff60]+");
        string codeFamily, chineseFamily;
        bool scanFonts;

        void SetupMixedFonts() {
            ApplyFontFamilies();
            Edit.UpdateUI += (s, e) => {
                if ((e.Change & (UpdateChange.Content | UpdateChange.VScroll)) != 0) scanFonts = true;
            };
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

        void StyleVisibleChinese() {
            if (codeFamily == chineseFamily) return;
            int first = Edit.DocLineFromVisible(Edit.FirstVisibleLine);
            if (first < 0 || first >= Edit.Lines.Count) return;
            int last = Math.Min(Edit.Lines.Count - 1, first + Edit.LinesOnScreen + 1);
            int start = Edit.Lines[first].Position, styled = Edit.GetEndStyled();
            int end = Math.Min(styled, Edit.Lines[last].EndPosition);
            if (end <= start) return;

            // Only touch already lexed runs, and restore the lexer's progress after changing styles.
            bool changed = false;
            try {
                foreach (Match run in Chinese.Matches(Edit.GetTextRange(start, end - start))) {
                    int position = start + run.Index;
                    int style = Edit.GetStyleAt(position);
                    if ((style & ChineseStyle) != 0) continue;
                    changed = true;
                    Edit.StartStyling(position);
                    Edit.SetStyling(run.Length, ChineseStyle | style);
                }
            } finally {
                if (changed) Edit.StartStyling(styled);
            }
        }
    }
}
