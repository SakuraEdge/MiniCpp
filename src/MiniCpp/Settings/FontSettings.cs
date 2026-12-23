using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;

namespace MiniCpp {
    internal static class FontSettings {
        internal const int Source=1, Minimum=8, Maximum=24;
        internal static int Clamp(int points){return Math.Max(Minimum,Math.Min(Maximum,points));}
        internal static readonly string[] Keys={"uiPt","sourcePt","issuePt","logPt","runIoPt","debugPt"};
        internal static readonly int[] Defaults={10,11,13,12,14,11};
        internal static readonly string[] Labels={"菜单、标签和状态栏","代码和行号","问题与中文建议","编译日志","运行输入与输出","调试变量"};
        static readonly Dictionary<string,Font> cache=new Dictionary<string,Font>();
        internal static readonly string DefaultUi = FirstInstalled("Microsoft YaHei", "Microsoft YaHei UI", "Noto Sans SC", "SimSun");
        internal static readonly string DefaultCode = FirstInstalled("Consolas", "Cascadia Mono", "Courier New");
        internal static string UiFamily { get; private set; }
        internal static string CodeFamily { get; private set; }
        static FontSettings() {
            UiFamily = DefaultUi;
            CodeFamily = DefaultCode;
        }
        internal static void Use(Preferences prefs) {
            UiFamily = prefs.UiFont;
            CodeFamily = prefs.CodeFont == "" ? UiFamily : prefs.CodeFont;
        }
        // WinForms establishes process DPI awareness while creating the first window.
        // Query the desktop baseline only when the window is ready for layout.
        static readonly Lazy<int> SystemDpi = new Lazy<int>(ReadSystemDpi);

        internal static string FirstInstalled(params string[] names) {
            foreach (string name in names) {
                if (string.IsNullOrWhiteSpace(name) || name.StartsWith("@")) continue;
                try {
                    using (var family = new FontFamily(name)) {
                        if (family.IsStyleAvailable(FontStyle.Regular)) return family.GetName(1033);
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

        internal static Font Get(int points, bool mono, int dpi = 0) {
            string family = mono ? CodeFamily : UiFamily;
            string key = family + ":" + points + ":" + dpi;
            Font font;
            if (!cache.TryGetValue(key, out font)) {
                font = new Font(family, dpi == 0 ? points : DisplayPoints(points, dpi), FontStyle.Regular, GraphicsUnit.Point);
                cache.Add(key, font);
            }
            return font;
        }
    }
}
