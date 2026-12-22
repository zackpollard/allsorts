using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using Tizen.Flutter.Embedding;

namespace Runner
{
    /// <summary>
    /// The number keys, which the TV keeps to itself until someone asks for them. The engine asks for other keys only.
    /// </summary>
    internal static class NumberKeys
    {
        /// <summary>While the window is in front. The only way open to apps from outside.</summary>
        private const int Topmost = 2;

        private static readonly IEnumerable<string> Names = Enumerable.Range(0, 10)
            .SelectMany(digit => new[] { $"{digit}", $"KP_{digit}" })
            .Concat(new[] { "minus", "period", "KP_Subtract", "KP_Decimal" });

        public static void Grab(FlutterDesktopView view)
        {
            try
            {
                IntPtr window = GetWindow(view);
                foreach (string name in Names)
                {
                    GrabKey(window, name, 0, 0, 0, Topmost);
                }
            }
            catch (Exception error) when (error is DllNotFoundException || error is EntryPointNotFoundException)
            {
                // On such a TV, numbers can still be typed on the screen.
                Tizen.Log.Warn("Allsorts", error.Message);
            }
        }

        [DllImport("flutter_tizen.so", EntryPoint = "FlutterDesktopViewGetNativeHandle")]
        private static extern IntPtr GetWindow(FlutterDesktopView view);

        [DllImport("libecore_wl2.so.1", EntryPoint = "ecore_wl2_window_keygrab_set")]
        private static extern byte GrabKey(
            IntPtr window, string name, int modifiers, int otherModifiers, int priority, int mode);
    }
}
