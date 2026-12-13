using System.Reflection;
using Godot;
using HarmonyLib;

namespace Turbo;

/// <summary>
/// A Harmony mod for the C# practice game, loaded by RevaMP's boot assembly:
///   postfix on Car._PhysicsProcess: twice the engine force
///   prefix on the static Main.Say: puts "[harmony] " in front of every message
/// The game's types are found by name in the game's assembly; nothing of the game is compiled in.
/// </summary>
public static class Mod
{
    public static void Load(Assembly game)
    {
        var harmony = new Harmony("revamp.practice.turbo");
        var car = game.GetType("PracticeCs.Car", true);
        var main = game.GetType("PracticeCs.Main", true);
        harmony.Patch(AccessTools.Method(car, "_PhysicsProcess"),
            postfix: new HarmonyMethod(typeof(Mod), nameof(CarPostfix)));
        harmony.Patch(AccessTools.Method(main, "Say"),
            prefix: new HarmonyMethod(typeof(Mod), nameof(SayPrefix)));
        System.Console.Error.WriteLine("[turbo] patched " + string.Join(", ", harmony.GetPatchedMethods()));
    }

    private static void CarPostfix(VehicleBody3D __instance) => __instance.EngineForce *= 2f;

    private static void SayPrefix(ref string text) => text = "[harmony] " + text;
}
