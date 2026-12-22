using System.Collections;
using System.Collections.Generic;
using System.Threading.Tasks;
using Tizen.Applications;
using Tizen.Flutter.Embedding;
using Tizen.System;

namespace Runner
{
    public class App : FlutterApplication
    {
        protected override void OnCreate()
        {
            base.OnCreate();

            GeneratedPluginRegistrant.RegisterPlugins(this);
            NumberKeys.Grab(View);
            new MethodChannel("client/device").SetMethodCallHandler(Answer);
        }

        private static async Task<object> Answer(MethodCall call)
        {
            switch (call.Method)
            {
                case "describe":
                    return Describe();
                case "decoders":
                    return Decoders.Ask((IDictionary)call.Arguments);
                case "shownRange":
                    // The TV can take almost half a second over this, and the app has to go on moving.
                    return await Task.Run(Screen.GetRange);
                case "open":
                    Open((IDictionary)call.Arguments);
                    return null;
                default:
                    throw new MissingPluginException();
            }
        }

        /// <summary>Shows a page in another app, or fails. Without one, the TV takes its browser.</summary>
        private static void Open(IDictionary wish)
        {
            var page = (string)wish["page"];
            var control = new AppControl { Operation = AppControlOperations.View };
            if (wish["app"] is string app)
            {
                control.ApplicationId = app;
                // YouTube reads the address from here. As the Uri it would open in the browser.
                control.ExtraData.Add("http://tizen.org/appcontrol/data/url", page);
            }
            else
            {
                control.Uri = page;
            }
            AppControl.SendLaunchRequest(control);
        }

        /// <summary>Leaves out what the TV does not say, which is not the same as no.</summary>
        private static Dictionary<string, object> Describe()
        {
            var facts = new Dictionary<string, object>
            {
                ["dataDirectory"] = Application.Current.DirectoryInfo.Data,
            };
            if (Information.TryGetValue("http://tizen.org/system/model_name", out string model))
            {
                facts["model"] = model;
            }
            if (Information.TryGetValue("http://tizen.org/feature/platform.version", out string version))
            {
                facts["platformVersion"] = version;
            }
            if (Information.TryGetValue("http://tizen.org/system/build.string", out string software))
            {
                facts["software"] = software;
            }
            if (Information.TryGetValue("com.samsung/featureconf/panel_resolution_width", out int width))
            {
                facts["panelWidth"] = width;
            }
            if (Information.TryGetValue("com.samsung/featureconf/hdr_support", out bool hasHdr))
            {
                facts["hasHdr"] = hasHdr;
            }
            if (Information.TryGetValue("com.samsung/featureconf/product.hdr10plus_support", out bool hasHdr10Plus))
            {
                facts["hasHdr10Plus"] = hasHdr10Plus;
            }
            return facts;
        }

        static void Main(string[] args)
        {
            var app = new App();
            app.Run(args);
        }
    }
}
