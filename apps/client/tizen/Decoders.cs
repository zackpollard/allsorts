using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;

namespace Runner
{
    /// <summary>
    /// The TV's own list of what its chip decodes. Samsung's player asks it the same way, but describes it nowhere.
    /// </summary>
    internal static class Decoders
    {
        private const string Library = "libtv-resource-information.so.1";

        /// <summary>Colour at half the size of the picture, as in every film.</summary>
        private const int HalfColour = 1;

        /// <summary>
        /// Answers yes or no to each question, or null when this TV has no such list. A question about video is
        /// the codec, bits, width, height and pictures a second. One about sound is just the codec.
        /// </summary>
        public static object Ask(IDictionary questions)
        {
            try
            {
                return new Dictionary<string, List<bool>>
                {
                    ["video"] = ((IList)questions["video"]).Cast<IList>().Select(CanDecode).ToList(),
                    ["sound"] = ((IList)questions["sound"]).Cast<string>().Select(HasSoundDecoder).ToList(),
                };
            }
            catch (Exception error) when (error is DllNotFoundException || error is EntryPointNotFoundException)
            {
                Tizen.Log.Warn("Everyfin", error.Message);
                return null;
            }
        }

        private static bool CanDecode(IList question)
        {
            var video = new Video
            {
                Codec = (string)question[0],
                Bits = (int)question[1],
                Width = (int)question[2],
                Height = (int)question[3],
                PerSecond = (int)question[4],
                Colour = HalfColour,
            };
            return FindVideoDecoder(ref video) >= 0;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
        private struct Video
        {
            public string Codec;
            public int Bits;
            public int Width;
            public int Height;
            public int PerSecond;
            public int Colour;
        }

        [DllImport(Library, EntryPoint = "ri_get_capable_video_category_id")]
        private static extern int FindVideoDecoder(ref Video video);

        [DllImport(Library, EntryPoint = "ri_is_supported_audio_codec")]
        [return: MarshalAs(UnmanagedType.I1)]
        private static extern bool HasSoundDecoder(string codec);
    }
}
