using System;
using System.Linq;
using System.Reflection;
using HarmonyLib;

namespace Probe;

/// <summary>
/// A Harmony mod for any Godot C# game, for a first test on a game we didn't build: logs that it loaded and how many
/// types the game's assembly has, then puts a postfix on each method named in REVAMP_PROBE
/// ("Namespace.Type::Method", several separated by ';') that logs the first three calls and every 1000th.
/// Nothing of the game is compiled in; types and methods are found by name at run time.
/// </summary>
public static class Mod
{
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, long> Calls = new();

    public static void Load(Assembly game)
    {
        Log($"loaded into '{game.GetName().Name}' {game.GetName().Version}, {game.GetTypes().Length} types, " +
            $".NET {Environment.Version}, Harmony {typeof(Harmony).Assembly.GetName().Version}");
        var harmony = new Harmony("revamp.probe");
        var want = Environment.GetEnvironmentVariable("REVAMP_PROBE") ?? "";
        foreach (var spec in want.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = spec.Split("::");
            var type = game.GetType(parts[0], false);
            if (type == null)
            {
                Log($"no type {parts[0]}");
                continue;
            }
            var methods = type.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance |
                                          BindingFlags.Static | BindingFlags.DeclaredOnly)
                .Where(m => m.Name == parts[1] && !m.IsAbstract && !m.IsGenericMethodDefinition).ToList();
            if (methods.Count == 0)
                Log($"no method {spec}");
            foreach (var m in methods)
            {
                try
                {
                    harmony.Patch(m, postfix: new HarmonyMethod(typeof(Mod), nameof(Postfix)));
                    Log($"patched {m.DeclaringType}.{m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name))})");
                }
                catch (Exception e)
                {
                    Log($"patching {spec} failed: {e.GetBaseException().Message}");
                }
            }
        }
    }

    private static void Postfix(MethodBase __originalMethod)
    {
        var key = __originalMethod.DeclaringType + "." + __originalMethod.Name;
        var n = Calls.AddOrUpdate(key, 1, (_, v) => v + 1);
        if (n <= 3 || n % 1000 == 0)
            Log($"{key} called ({n})");
    }

    // To stderr, and to probe.log next to this file: a Windows game (also under Proton) has no console to write to.
    private static void Log(string text)
    {
        Console.Error.WriteLine("[probe] " + text);
        try
        {
            System.IO.File.AppendAllText(System.IO.Path.Combine(
                System.IO.Path.GetDirectoryName(typeof(Mod).Assembly.Location) ?? ".", "probe.log"), "[probe] " + text + Environment.NewLine);
        }
        catch (System.IO.IOException)
        {
        }
    }
}
