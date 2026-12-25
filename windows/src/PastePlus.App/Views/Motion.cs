using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media.Animation;

namespace PastePlus.App.Views;

/// <summary>让一个属性从现在的值走到新的值。</summary>
internal static class Motion
{
    public static readonly bool IsEnabled = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    public static EasingFunctionBase Out => new CubicEase { EasingMode = EasingMode.EaseOut };
    public static EasingFunctionBase In => new CubicEase { EasingMode = EasingMode.EaseIn };
    /// <summary>略微冲过头再回来。</summary>
    public static EasingFunctionBase Spring(double amplitude = 0.5) => new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = amplitude };

    /// <param name="property">透明度或变换上的属性，例如 Opacity、TranslateY、ScaleX。</param>
    /// <param name="from">不写时从现在的值开始。</param>
    /// <param name="delay">等多少秒再开始，这期间保持现在的值。</param>
    public static void To(DependencyObject target, string property, double to, double seconds, EasingFunctionBase? easing = null, double? from = null, double delay = 0) =>
        Begin(target, property, new DoubleAnimation
        {
            From = from, To = to, BeginTime = TimeSpan.FromSeconds(delay), Duration = new Duration(TimeSpan.FromSeconds(seconds)), EasingFunction = easing ?? Out,
        });

    /// <param name="keys">第几秒走到哪个值。</param>
    public static void Through(DependencyObject target, string property, params (double At, double Value)[] keys)
    {
        var animation = new DoubleAnimationUsingKeyFrames();
        foreach (var (at, value) in keys)
        {
            animation.KeyFrames.Add(new EasingDoubleKeyFrame { KeyTime = KeyTime.FromTimeSpan(TimeSpan.FromSeconds(at)), Value = value, EasingFunction = Out });
        }
        Begin(target, property, animation);
    }

    private static void Begin(DependencyObject target, string property, Timeline animation)
    {
        Storyboard.SetTarget(animation, target);
        Storyboard.SetTargetProperty(animation, property);
        var story = new Storyboard();
        story.Children.Add(animation);
        story.Begin();
    }
}
