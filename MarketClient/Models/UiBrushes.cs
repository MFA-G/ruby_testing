using Avalonia.Media;

namespace MarketClient.Models;

/// <summary>
/// Cached static brushes for zero-allocation, compile-time-safe DataGrid bindings.
/// </summary>
public static class UiBrushes
{
    public static readonly IBrush Bone = SolidColorBrush.Parse("#E5E0D8");
    public static readonly IBrush Muted = SolidColorBrush.Parse("#9CA3AF");
    public static readonly IBrush Gold = SolidColorBrush.Parse("#C2A878");
    public static readonly IBrush Amber = SolidColorBrush.Parse("#F59E0B");
    public static readonly IBrush Green = SolidColorBrush.Parse("#4ADE80");
    public static readonly IBrush Red = SolidColorBrush.Parse("#F87171");
    public static readonly IBrush Blue = SolidColorBrush.Parse("#60A5FA");
    public static readonly IBrush Purple = SolidColorBrush.Parse("#C084FC");
    public static readonly IBrush Teal = SolidColorBrush.Parse("#2DD4BF");
}
