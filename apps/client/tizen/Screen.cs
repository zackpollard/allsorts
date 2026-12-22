using System;
using System.Runtime.InteropServices;

namespace Runner
{
    /// <summary>What the TV makes of the picture.</summary>
    internal static class Screen
    {
        /// <summary>0 for a picture without HDR, 1 for HDR10, 2 for HLG, 3 for HDR10+. Null when the TV does not say.</summary>
        public static object GetRange()
        {
            try
            {
                return GetHdrType(out int type) == 0 ? type : (object)null;
            }
            catch (Exception error) when (error is DllNotFoundException || error is EntryPointNotFoundException)
            {
                Tizen.Log.Warn("Allsorts", error.Message);
                return null;
            }
        }

        [DllImport("libavoc.so", EntryPoint = "avoc_get_hdr_type")]
        private static extern int GetHdrType(out int type);
    }
}
