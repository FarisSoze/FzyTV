using Tizen.Flutter.Embedding;

namespace Runner
{
    public class App : FlutterApplication
    {
        protected override void OnCreate()
        {
            base.OnCreate();

            GeneratedPluginRegistrant.RegisterPlugins(this);
            new Tizen.Flutter.Embedding.MethodChannel("fzytv/diagnostics").SetMethodCallHandler(call =>
            {
                if (call.Method != "model") return null;
                return Tizen.System.Information.TryGetValue<string>("http://tizen.org/system/model_name", out var model)
                    ? model : "unknown";
            });
        }

        static void Main(string[] args)
        {
            var app = new App();
            app.Run(args);
        }
    }
}
