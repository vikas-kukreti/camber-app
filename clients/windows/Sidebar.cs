using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Planner.Components;
using static Planner.Components.UI;

namespace Planner;

sealed partial class Agenda
{
    readonly PlanNavigation navigation = new();
    PlanLocation location => navigation.Current;
    Page page => location.Page;
    bool inboxOpen => page == Page.Inbox;
    DateTime selected => location.Agenda ?? DateTime.Today;
    DateTime captureDate => location.CaptureDate(DateTime.Today);
    readonly NavigationPane sidebar = new() { Background = Brushes.Transparent };
    readonly Border sidebarCanvas = new() { Background = Theme.Paper, IsHitTestVisible = false };
    Action<int>? updateSidebar;
    NavigationItem settingsItem = null!;
    StackPanel? settingsBody;
    Func<bool>? canLeaveSettings;
    Action? focusSync;
    ReturnPoint beforeSettings;
    Control? settingsOpener;
    bool inSettings => settingsBody != null;

    // Settings owns its form until navigation succeeds. Keep the agenda
    // location (including a selected date, month and history) untouched.
    bool LeaveSettings(bool restore = false)
    {
        if (!inSettings) return true;
        if (canLeaveSettings?.Invoke() == false) return false;
        settingsBody = null;
        canLeaveSettings = null;
        refreshSettings = focusSync = null;
        refreshSync?.Invoke();
        var opener = settingsOpener;
        settingsOpener = null;
        ShowLocation(beforeSettings with { Focus = restore ? beforeSettings.Focus : null });
        if (restore && opener?.IsVisible == true) opener.Focus();
        return true;
    }

    ReturnPoint Origin() => inSettings ? beforeSettings :
        new(location, viewport.VerticalOffset, folded, (Keyboard.FocusedElement as Control)?.Tag);
    object? restoreFocus;
    void ShowLocation(ReturnPoint? point = null)
    {
        DismissNotice();
        dismissDaySummary = null;
        folded = point?.Folded ?? true;
        restoreFocus = point?.Focus;
        Draw();
        restoreFocus = null;
        viewport.ScrollToVerticalOffset(point?.Scroll ?? 0);
    }

    void AllUpcoming() => ShowLocation(navigation.Back(overview: true));

    void ChooseDate()
    {
        navigation.ChooseDate(Origin());
        ShowLocation(new(location, 0, true, "Calendar month"));
    }

    void Back()
    {
        if (inSettings) LeaveSettings(restore: true);
        else if (location.ChoosingDate) AllUpcoming();
        else if (location.Month) toggleMonth?.Invoke();
        else if (navigation.CanGoBack) ShowLocation(navigation.Back());
    }

    void SelectDay(DateTime value)
    {
        if (location.Agenda == value.Date) return;
        navigation.Select(value, Origin());
        // A list heading and a picker cell both lead to the selected day.
        // Keep the original trigger in history for the return to the list.
        ShowLocation(new(location, 0, true, value.Date));
    }

    void OpenDestination(DateTime? value)
    {
        var origin = Origin();
        if (!LeaveSettings()) return;
        navigation.Reveal(value, DateTime.Today, origin);
        ShowLocation();
    }

    void Navigate(Page destination)
    {
        var origin = Origin();
        if (inSettings && (!LeaveSettings() || destination == page || state?["breakPrompt"] != null)) return;
        if (destination == Page.Upcoming && (location.Agenda != null || location.ChoosingDate)) { AllUpcoming(); return; }
        if (page == destination && destination != Page.Today) { viewport.ScrollToTop(); return; }
        if (destination == Page.Progress)
        {
            if (navigation.PreviousPage == Page.Progress) { ShowLocation(navigation.Back()); return; }
            progressDate = inboxOpen || selected > DateTime.Today ? DateTime.Today : selected;
            progressDay = null;
        }
        navigation.Navigate(destination, origin);
        ShowLocation();
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    [StructLayout(LayoutKind.Sequential)]
    struct FrameMargins { public int Left, Right, Top, Bottom; }

    [DllImport("dwmapi.dll")]
    static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref FrameMargins margins);

    void SidebarMaterial(bool enabled)
    {
        // System theme normally does this at SourceInitialized. Re-establish
        // the frame and clear color even if the target was previously opaque.
        const int systemBackdropType = 38; // DWMWA_SYSTEMBACKDROP_TYPE
        int mica = 2; // DWMSBT_MAINWINDOW
        var glass = new FrameMargins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        bool available = false;
        if (enabled && OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22621) &&
            PresentationSource.FromVisual(this) is HwndSource { CompositionTarget: { } target } source &&
            DwmSetWindowAttribute(source.Handle, systemBackdropType, ref mica, sizeof(int)) == 0 &&
            DwmExtendFrameIntoClientArea(source.Handle, ref glass) == 0)
        {
            target.BackgroundColor = Colors.Transparent;
            available = true;
        }
        Background = stage.Background = available ? Brushes.Transparent : Theme.Paper;
        sidebarCanvas.Opacity = available ? Design.SidebarCanvasPercent / 100d : 1;
    }

    Grid Workspace(StackPanel content)
    {
        var topBar = new StackPanel { Children = { header, SyncRecovery() } };
        var bottomBar = new StackPanel { Children = { notice, player } };
        var pane = ReadingColumn(viewport, topBar, viewport, bottomBar);
        // Route the wheel in the gaps to the pane, never to a projected row.
        pane.Background = Brushes.Transparent;
        var shell = ReadingRow(pane, sidebar, pane);
        // Match the resting phone dock over a canvas that admits a little Mica.
        // Only the navigation pane determines the Auto column's width.
        shell.Children.Insert(0, sidebarCanvas);
        shell.Children.Insert(1, new Border {
            Background = Theme.Surface, Opacity = Design.SidebarSurfacePercent / 100d, IsHitTestVisible = false
        });
        ScrollBackdrop(pane, content, topBar, bottomBar);
        topBar.MaxWidth = viewport.MaxWidth = bottomBar.MaxWidth = Design.WorkspaceWidth;
        foreach (var (target, path) in new[] {
            (Page.Today, Symbol.Sun), (Page.Inbox, Symbol.Inbox), (Page.Upcoming, Symbol.Calendar),
            (Page.Progress, Symbol.Progress)
        })
        {
            var item = sidebar.Add(target.ToString(), path, () => Navigate(target));
            AutomationProperties.SetAcceleratorKey(item, $"Ctrl+{(int)target + 1}");
            updateSidebar += open => item.Select(!inSettings && page == target, target == Page.Inbox ? open : 0);
        }
        sidebar.Add("Suggestions", Symbol.Bulb, Suggestions, utility: true, hint: "Suggestions for Today");
        settingsItem = sidebar.Add("Settings", Symbol.Settings, Settings, utility: true);
        updateSidebar += _ =>
        {
            settingsItem.Select(inSettings);
            settingsItem.ToolTip = "Settings (Ctrl+,)";
        };
        AutomationProperties.SetAcceleratorKey(settingsItem, "Ctrl+,");
        shell.SizeChanged += (_, e) =>
        {
            var layout = WorkspaceLayout.At(e.NewSize.Width);
            var gutter = layout.Gutter;
            shortPlan = e.NewSize.Height < 600;
            const int top = 12; // Native caption and window controls sit above the client.
            sidebar.Resize(layout, top, shortPlan ? 12 : 18);
            topBar.Margin = new Thickness(gutter, top, gutter, 0);
            viewport.Margin = bottomBar.Margin = new Thickness(gutter, 0, gutter, 0);
            arrangePlan?.Invoke();
        };
        viewport.SizeChanged += (_, _) => arrangePlan?.Invoke();
        Theme.OnTypeChange(shell, () => arrangePlan?.Invoke());
        plan = shell;
        // Keep the content canvas opaque even while the whole plan fades
        // during timer expansion. Only the sidebar reveals the HWND material.
        var canvas = new Border { Background = Theme.Paper, IsHitTestVisible = false };
        void FitCanvas() => canvas.Margin = new Thickness(pane.TranslatePoint(new Point(), shell).X, 0, 0, 0);
        pane.SizeChanged += (_, _) => FitCanvas();
        shell.SizeChanged += (_, _) => FitCanvas();
        stage.Children.Add(canvas);
        stage.Children.Add(plan);
        BuildCapture();
        return stage;
    }
}
