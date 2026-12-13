// Probe: does .NET's DOTNET_STARTUP_HOOKS run inside an exported Godot C# game? (It is the cheapest way in.)
internal class StartupHook
{
    public static void Initialize() => System.Console.WriteLine("[hookprobe] startup hook ran");
}
