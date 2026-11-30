using Avalonia;
using MarketClient.Services;

namespace MarketClient;

internal static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Contains("--smoke-test"))
        {
            return RunHeadlessSmokeTestAsync().GetAwaiter().GetResult();
        }

        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
        return 0;
    }

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .WithInterFont()
            .LogToTrace();

    private static async Task<int> RunHeadlessSmokeTestAsync()
    {
        using var api = new MarketApiClient();
        using var ws = new MarketWebSocketClient();

        var items = await api.GetItemsAsync();
        var stash = await api.GetStashAsync();
        var listings = await api.GetListingsAsync(limit: 5);
        var fee = await api.GetFeePreviewAsync(items.Items[0].Id, items.Items[0].BasePrice, 1);

        Console.WriteLine($"[C# REST OK] Categories={items.Categories.Count}, Items={items.Items.Count}, Player={stash.User.Username}, Roubles={stash.User.Roubles:N0}, ActiveListings={listings.Count}, SampleFee={fee.Fee:N0}");

        var received = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var eventCount = 0;

        ws.EventReceived += ev =>
        {
            var n = Interlocked.Increment(ref eventCount);
            if (n <= 3)
            {
                Console.WriteLine($"[C# WS EVENT #{n}] {ev.Event} | {ev.ItemName} | price={ev.PricePerUnit} | new={ev.NewPrice}");
            }
            if (n >= 3)
            {
                received.TrySetResult("ok");
            }
        };

        ws.Start();
        var completed = await Task.WhenAny(received.Task, Task.Delay(TimeSpan.FromSeconds(5)));
        if (completed != received.Task)
        {
            Console.Error.WriteLine($"[C# WS WARN] Only received {eventCount} events within 5s");
            return eventCount > 0 ? 0 : 1;
        }

        Console.WriteLine($"[C# WS OK] Deserialized {eventCount}+ real-time events from go-market-engine!");
        return 0;
    }
}
