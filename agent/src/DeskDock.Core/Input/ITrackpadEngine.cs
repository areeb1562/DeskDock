namespace DeskDock.Core.Input;

/// <summary>
/// Provides allowlisted relative cursor movement, mouse button, and wheel scrolling controls.
/// </summary>
public interface ITrackpadEngine
{
    void MoveRelative(double dx, double dy);
    void SendButton(string button, string action);
    void Scroll(double dx, double dy);
    void TypeText(string text);
    void SendKey(string key, int count = 1);
}

