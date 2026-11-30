using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using MarketClient.Models;

namespace MarketClient.Services;

/// <summary>
/// Auto-reconnecting WebSocket client that streams NEW_LISTING, ITEM_SOLD, and
/// PRICE_UPDATE events from go-market-engine (ws://127.0.0.1:8080/ws).
/// </summary>
public sealed class MarketWebSocketClient : IDisposable
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    private readonly Uri _wsUri;
    private readonly CancellationTokenSource _cts = new();
    private Task? _loopTask;

    public event Action<MarketEventDto>? EventReceived;
    public event Action<bool, string>? ConnectionStateChanged;

    public MarketWebSocketClient(string? wsUrl = null)
    {
        var raw = wsUrl ?? Environment.GetEnvironmentVariable("GO_WS_URL") ?? "ws://127.0.0.1:8080/ws";
        _wsUri = new Uri(raw);
    }

    public void Start()
    {
        if (_loopTask is not null) return;
        _loopTask = Task.Run(() => RunLoopAsync(_cts.Token));
    }

    private async Task RunLoopAsync(CancellationToken ct)
    {
        var buffer = new byte[8192];

        while (!ct.IsCancellationRequested)
        {
            using var ws = new ClientWebSocket();
            try
            {
                ConnectionStateChanged?.Invoke(false, "CONNECTING...");
                await ws.ConnectAsync(_wsUri, ct);
                ConnectionStateChanged?.Invoke(true, "LIVE");

                using var ms = new MemoryStream();
                while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
                {
                    ms.SetLength(0);
                    WebSocketReceiveResult result;
                    do
                    {
                        result = await ws.ReceiveAsync(new ArraySegment<byte>(buffer), ct);
                        if (result.MessageType == WebSocketMessageType.Close)
                        {
                            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "closing", ct);
                            break;
                        }
                        ms.Write(buffer, 0, result.Count);
                    } while (!result.EndOfMessage);

                    if (result.MessageType != WebSocketMessageType.Text || ms.Length == 0)
                        continue;

                    var json = Encoding.UTF8.GetString(ms.GetBuffer(), 0, (int)ms.Length);
                    var ev = JsonSerializer.Deserialize<MarketEventDto>(json, JsonOptions);
                    if (ev is not null && !string.IsNullOrEmpty(ev.Event))
                    {
                        EventReceived?.Invoke(ev);
                    }
                }
            }
            catch (OperationCanceledException)
            {
                break;
            }
            catch
            {
                ConnectionStateChanged?.Invoke(false, "RECONNECTING...");
            }

            try
            {
                await Task.Delay(TimeSpan.FromMilliseconds(1500), ct);
            }
            catch (OperationCanceledException)
            {
                break;
            }
        }
    }

    public void Dispose()
    {
        _cts.Cancel();
        _cts.Dispose();
    }
}
