using PinchRemote.Core;

namespace PinchRemote;

/// The watch sends Windows shortcuts. These do the same on a Mac.
static class Shortcuts
{
    const ushort Shift = 0x10, Control = 0x11, Option = 0x12, Command = 0x5B;

    static readonly (ushort[] From, ushort[] To)[] whole =
    [
        ([Option, 0x09], [Command, 0x09]),              // switch programs
        ([Command, 0x44], [0x7A]),                      // show the desktop: F11
        ([Shift, Command, 0x53], [Shift, Command, 0x34]),  // picture of part of the screen
        ([Option, 0x73], [Command, 0x57]),              // close the window
    ];

    public static void Name()
    {
        KeyCodes.Named[Control] = "Control";
        KeyCodes.Named[Option] = "Option";
        KeyCodes.Named[Command] = "Command";
    }

    public static ushort[] Translate(ushort[] keys)
    {
        // Ctrl by itself is a key like any other, for instance to skip text in a game.
        if (keys.Length < 2 || keys.All(KeyCodes.IsModifier)) return keys;
        foreach (var (from, to) in whole) if (from.Length == keys.Length && from.All(keys.Contains)) return to;
        return [.. keys.Select(k => k switch { Control => Command, Command => Control, _ => k })];
    }
}
