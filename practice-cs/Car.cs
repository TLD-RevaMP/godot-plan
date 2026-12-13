using Godot;

namespace PracticeCs;

/// <summary>
/// The practice game's car in C#: four wheels, rear-wheel drive, front at +Z (VehicleBody3D drives toward +Z).
/// </summary>
public partial class Car : VehicleBody3D
{
    public const float MaxEngineForce = 4000f;
    public const float Drag = 3.5f;

    /// <summary>-1..1, set by whoever drives (here: the test).</summary>
    public float Throttle { get; set; }

    public override void _Ready()
    {
        Mass = 1000f;
        CenterOfMassMode = CenterOfMassModeEnum.Custom;
        CenterOfMass = new Vector3(0, 0.2f, 0);
        AddBox(new Vector3(1.8f, 0.6f, 4f), new Vector3(0, 0.6f, 0), new Color(0.6f, 0.2f, 0.15f));
        AddBox(new Vector3(1.6f, 0.6f, 2f), new Vector3(0, 1.2f, -0.3f), new Color(0.1f, 0.12f, 0.15f));
        foreach (var (x, z, front) in new[] { (0.85f, 1.3f, true), (-0.85f, 1.3f, true), (0.85f, -1.3f, false), (-0.85f, -1.3f, false) })
        {
            var wheel = new VehicleWheel3D
            {
                Position = new Vector3(x, 0.3f, z),
                UseAsSteering = front,
                UseAsTraction = !front,
                WheelRadius = 0.35f,
                WheelRestLength = 0.3f,
                SuspensionTravel = 0.25f,
                SuspensionStiffness = 40f,
                WheelFrictionSlip = 2.5f,
                WheelRollInfluence = 0.2f,
            };
            wheel.AddChild(new MeshInstance3D
            {
                Mesh = new CylinderMesh { TopRadius = 0.35f, BottomRadius = 0.35f, Height = 0.25f },
                Rotation = new Vector3(0, 0, Mathf.Pi / 2),
            });
            AddChild(wheel);
        }
    }

    public override void _PhysicsProcess(double delta)
    {
        EngineForce = Throttle * MaxEngineForce;
        Brake = Throttle == 0f ? 40f : 0f;
        var v = LinearVelocity;
        ApplyCentralForce(-v * v.Length() * Drag);
    }

    private void AddBox(Vector3 size, Vector3 pos, Color color)
    {
        AddChild(new MeshInstance3D
        {
            Mesh = new BoxMesh { Size = size, Material = new StandardMaterial3D { AlbedoColor = color } },
            Position = pos,
        });
        AddChild(new CollisionShape3D { Shape = new BoxShape3D { Size = size }, Position = pos });
    }
}
