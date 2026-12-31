using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Planner.Components;

static class TemplateBrushes
{
    [STAThread]
    static void Main()
    {
        var app = new Application();
        app.Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("pack://application:,,,/Controls.xaml") });
        var form = new StackPanel();
        UI.MinutePresets(form, "Estimate", [15, 25], () => 25, _ => { });
        var choices = (Panel)((GroupBox)form.Children[0]).Content;
        var preset = (RadioButton)choices.Children[1];
        var item = new NavigationItem("Today", UI.Symbol.Sun, () => { });
        item.Select(true);
        form.Children.Add(item);
        var toggle = UI.SettingSwitch("Timer sounds");
        form.Children.Add(toggle);

        // WPF can freeze a shared brush during template expansion, even
        // when its border is hidden. RefreshTheme must still be able to recolor it.
        form.Measure(new Size(400, 500));
        form.Arrange(new Rect(0, 0, 400, 500));
        static Border Part(Control owner, string name) => (Border)owner.Template.FindName(name, owner);
        static void Live(Brush actual, SolidColorBrush expected, string part)
        {
            if (actual != expected || expected.IsFrozen)
                throw new InvalidOperationException($"{part} must use the mutable theme brush.");
        }
        Live(Part(preset, "Focus").BorderBrush, Theme.Accent, "Estimate focus");
        Live(Part(item, "Focus").BorderBrush, Theme.Accent, "Sidebar focus");
        Live(Part(item, "Feedback").Background, Theme.Muted, "Sidebar hover");
        Live(Part(toggle, "Thumb").Background, Theme.Paper, "Switch thumb");
        Live(Part(item, "Face").Background, Theme.SidebarSelection, "Sidebar selection");
        if (item.Background.Opacity != .13 || Theme.SidebarSelection.Color != Theme.Accent.Color)
            throw new InvalidOperationException("Sidebar selection must tint the backdrop with 13% accent.");
    }
}
