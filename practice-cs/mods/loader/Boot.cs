using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.Loader;

namespace RevaMP;

/// <summary>
/// Started by the native shim before Godot loads the game's assembly. Waits for the game's assembly (the one with
/// Godot's generated <c>GodotPlugins.Game.Main</c>), then loads every mod in <c>mods/</c> next to this file into the
/// same load context as the game, so the mods see the game's own Godot types, and calls each mod's
/// <c>public static void Load(Assembly game)</c>. Libraries the mods need (Harmony) go in <c>mods/lib/</c>.
/// </summary>
public static class Boot
{
    private static string _dir;
    private static bool _done;

    [UnmanagedCallersOnly]
    public static void Init()
    {
        try
        {
            _dir = Path.GetDirectoryName(typeof(Boot).Assembly.Location);
            Log($"started in load context '{AssemblyLoadContext.GetLoadContext(typeof(Boot).Assembly)?.Name}'");
            AppDomain.CurrentDomain.AssemblyLoad += (_, e) => Check(e.LoadedAssembly);
            foreach (var a in AppDomain.CurrentDomain.GetAssemblies())
                Check(a);
        }
        catch (Exception e)
        {
            Log("failed: " + e);
        }
    }

    private static void Check(Assembly a)
    {
        if (_done || a.IsDynamic || a.GetType("GodotPlugins.Game.Main", false) == null)
            return;
        _done = true;
        var context = AssemblyLoadContext.GetLoadContext(a);
        Log($"game assembly {a.GetName().Name} loaded, in load context '{context?.Name}'");
        var lib = Path.Combine(_dir, "mods", "lib");
        context.Resolving += (ctx, name) =>
        {
            var path = Path.Combine(lib, name.Name + ".dll");
            return File.Exists(path) ? ctx.LoadFromAssemblyPath(path) : null;
        };
        var mods = Path.Combine(_dir, "mods");
        foreach (var path in Directory.Exists(mods) ? Directory.GetFiles(mods, "*.dll").OrderBy(p => p) : Enumerable.Empty<string>())
        {
            try
            {
                var mod = context.LoadFromAssemblyPath(path);
                var entry = mod.GetTypes().Select(t => t.GetMethod("Load", BindingFlags.Public | BindingFlags.Static, new[] { typeof(Assembly) }))
                    .FirstOrDefault(m => m != null);
                if (entry == null)
                {
                    Log($"{Path.GetFileName(path)}: no public static Load(Assembly)");
                    continue;
                }
                entry.Invoke(null, new object[] { a });
                Log($"{Path.GetFileName(path)}: loaded");
            }
            catch (Exception e)
            {
                Log($"{Path.GetFileName(path)}: {e.GetBaseException().Message}");
            }
        }
    }

    // To stderr, and to revamp-boot.log next to this file (a Windows game has no console to write to).
    private static void Log(string text)
    {
        Console.Error.WriteLine("[revamp-boot] " + text);
        try
        {
            File.AppendAllText(Path.Combine(_dir ?? ".", "revamp-boot.log"), "[revamp-boot] " + text + Environment.NewLine);
        }
        catch (IOException)
        {
        }
    }
}
