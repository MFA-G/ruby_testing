using Avalonia.Controls;
using Avalonia.Interactivity;
using MarketClient.Models;
using MarketClient.ViewModels;

namespace MarketClient.Views;

public partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        Opened += async (_, _) =>
        {
            if (DataContext is MainWindowViewModel vm)
                await vm.InitializeAsync();
        };
    }

    private async void OnBuyListingClick(object? sender, RoutedEventArgs e)
    {
        if (DataContext is MainWindowViewModel vm &&
            sender is Button { DataContext: ListingDto listing })
        {
            await vm.BuyListingCommand.ExecuteAsync(listing);
        }
    }

    private void OnOpenListModalClick(object? sender, RoutedEventArgs e)
    {
        if (DataContext is MainWindowViewModel vm &&
            sender is Button { DataContext: StashItemDto stashItem })
        {
            vm.OpenListModalCommand.Execute(stashItem);
        }
    }

    private void OnEditListingClick(object? sender, RoutedEventArgs e)
    {
        if (DataContext is MainWindowViewModel vm &&
            sender is Button { DataContext: ListingDto listing })
        {
            vm.OpenEditModalCommand.Execute(listing);
        }
    }

    private async void OnCancelListingClick(object? sender, RoutedEventArgs e)
    {
        if (DataContext is MainWindowViewModel vm &&
            sender is Button { DataContext: ListingDto listing })
        {
            await vm.CancelListingCommand.ExecuteAsync(listing);
        }
    }
}
