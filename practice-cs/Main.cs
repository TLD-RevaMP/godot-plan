using System.Linq;
using Godot;

namespace PracticeCs;

/// <summary>
/// The C# practice game: flat ground, a road and a car. With <c>-- --test=drive --results=PATH</c> it drives the car
/// for 8 seconds at full throttle and writes how far it went as JSON, then quits.
/// </summary>
public partial class Main : Node3D
{
    private Car _car;

    /// <summary>Prints a message and returns it (a static method, for mods to patch).</summary>
    public static string Say(string text)
    {
        GD.Print("[practice-cs] ", text);
        return text;
    }

    public override void _Ready()
    {
        AddChild(new DirectionalLight3D { RotationDegrees = new Vector3(-50, -30, 0), ShadowEnabled = true });
        AddChild(new WorldEnvironment
        {
            Environment = new Environment
            {
                BackgroundMode = Environment.BGMode.Sky,
                Sky = new Sky { SkyMaterial = new ProceduralSkyMaterial() },
                AmbientLightSource = Environment.AmbientSource.Sky,
            },
        });
        var ground = new StaticBody3D { Name = "Ground" };
        var size = new Vector3(400, 1, 4000);
        ground.AddChild(new CollisionShape3D { Shape = new BoxShape3D { Size = size }, Position = new Vector3(0, -0.5f, 0) });
        ground.AddChild(new MeshInstance3D
        {
            Mesh = new BoxMesh { Size = size, Material = new StandardMaterial3D { AlbedoColor = new Color(0.62f, 0.55f, 0.38f) } },
            Position = new Vector3(0, -0.5f, 0),
        });
        ground.AddChild(new MeshInstance3D
        {
            Mesh = new BoxMesh { Size = new Vector3(8, 0.02f, 4000), Material = new StandardMaterial3D { AlbedoColor = new Color(0.18f, 0.18f, 0.19f) } },
            Position = new Vector3(0, 0.01f, 0),
        });
        AddChild(ground);

        _car = new Car { Name = "Car", Position = new Vector3(2, 1, -1500) };
        AddChild(_car);
        var cam = new Camera3D { Position = new Vector3(-6, 3, -1508), Current = true };
        AddChild(cam);
        cam.LookAt(_car.Position, Vector3.Up);

        Say("Playing alone (C#)");
        var args = OS.GetCmdlineUserArgs();
        if (args.Contains("--test=drive"))
        {
            var results = args.FirstOrDefault(a => a.StartsWith("--results="))?.Substring("--results=".Length);
            RunDrive(results);
        }
    }

    private async void RunDrive(string results)
    {
        var tree = GetTree();
        await ToSignal(tree.CreateTimer(2.0, true, true), SceneTreeTimer.SignalName.Timeout);
        var start = _car.GlobalPosition;
        _car.Throttle = 1f;
        await ToSignal(tree.CreateTimer(8.0, true, true), SceneTreeTimer.SignalName.Timeout);
        var metres = (_car.GlobalPosition - start).Length();
        var upright = _car.GlobalBasis.Y.Y > 0.9f;
        var said = Say($"Drove {metres:F1} m");
        var ok = metres > 30f && upright;
        if (!string.IsNullOrEmpty(results))
        {
            using var f = FileAccess.Open(results, FileAccess.ModeFlags.Write);
            f?.StoreString(Json.Stringify(new Godot.Collections.Dictionary
            {
                { "ok", ok }, { "metres", metres }, { "upright", upright }, { "said", said },
            }));
        }
        tree.Quit(ok ? 0 : 1);
    }
}
