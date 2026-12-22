using System.Collections.Generic;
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
            new MethodChannel("client/device").SetMethodCallHandler(Describe);
        }

        private static object Describe(MethodCall call)
        {
            if (call.Method != "describe")
            {
                throw new MissingPluginException();
            }

            Information.TryGetValue("http://tizen.org/system/model_name", out string model);
            return new Dictionary<string, string>
            {
                ["dataDirectory"] = Application.Current.DirectoryInfo.Data,
                ["model"] = model ?? "",
            };
        }

        static void Main(string[] args)
        {
            var app = new App();
            app.Run(args);
        }
    }
}
