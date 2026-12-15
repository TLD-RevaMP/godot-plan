// Lists what a .NET assembly shipped with a Godot C# game shows to anyone who has the game: its types, their
// methods with the size of their IL (the compiled code, which decompilers turn back into C#), the strings it
// holds, and what its .pdb (debug symbols) next to it adds: source file names and lines, and any embedded source.
// For learning what a finished game ships (notes/what-a-godot-game-ships.md). Reads metadata only; it doesn't
// decompile anything.
//     dotnet run -- Game.dll [Game.pdb]
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

if (args.Length < 1) { Console.Error.WriteLine("usage: asmlist Game.dll [Game.pdb]"); return 2; }
using var pe = new PEReader(File.OpenRead(args[0]));
var md = pe.GetMetadataReader();
Console.WriteLine($"{Path.GetFileName(args[0])}: {md.GetString(md.GetAssemblyDefinition().Name)} " +
                  $"{md.GetAssemblyDefinition().Version}, {md.TypeDefinitions.Count} types, {md.MethodDefinitions.Count} methods");
foreach (var th in md.TypeDefinitions)
{
    var t = md.GetTypeDefinition(th);
    var name = md.GetString(t.Name);
    if (name == "<Module>") continue;
    var ns = md.GetString(t.Namespace);
    var fields = t.GetFields().Select(f => md.GetString(md.GetFieldDefinition(f).Name)).ToList();
    Console.WriteLine($"type {(ns.Length > 0 ? ns + "." : "")}{name}: fields {string.Join(", ", fields)}");
    foreach (var mh in t.GetMethods())
    {
        var m = md.GetMethodDefinition(mh);
        var il = m.RelativeVirtualAddress != 0 ? pe.GetMethodBody(m.RelativeVirtualAddress).Size : 0;
        Console.WriteLine($"  method {md.GetString(m.Name)}: {il} bytes of IL");
    }
}
var strings = new List<string>();
for (var h = MetadataTokens.UserStringHandle(1); !h.IsNil; h = md.GetNextHandle(h))
    strings.Add(md.GetUserString(h));
Console.WriteLine($"{strings.Count} string literals, e.g.: {string.Join(" | ", strings.Take(8).Select(s => s.Length > 40 ? s[..40] + "..." : s))}");
if (args.Length > 1 && File.Exists(args[1]))
{
    using var provider = MetadataReaderProvider.FromPortablePdbStream(File.OpenRead(args[1]));
    var pdb = provider.GetMetadataReader();
    var docs = pdb.Documents.Select(d => pdb.GetString(pdb.GetDocument(d).Name)).ToList();
    var embeddedIn = pdb.CustomDebugInformation.Select(h => pdb.GetCustomDebugInformation(h))
        .Where(c => pdb.GetGuid(c.Kind) == new Guid("0E8A571B-6926-466E-B4AD-8AB04611F5FE") && c.Parent.Kind == HandleKind.Document)
        .Select(c => Path.GetFileName(pdb.GetString(pdb.GetDocument((DocumentHandle)c.Parent).Name))).ToList();
    Console.WriteLine($"embedded: {string.Join(", ", embeddedIn)}");
    Console.WriteLine($"source paths: {docs.Count(Path.IsPathRooted)} of {docs.Count} absolute (the build machine's own folders)");
    var points = pdb.MethodDebugInformation.Sum(h => pdb.GetMethodDebugInformation(h).GetSequencePoints().Count());
    var embedded = pdb.CustomDebugInformation.Count(h =>
        pdb.GetGuid(pdb.GetCustomDebugInformation(h).Kind) == new Guid("0E8A571B-6926-466E-B4AD-8AB04611F5FE"));
    Console.WriteLine($"{Path.GetFileName(args[1])}: {docs.Count} source files ({string.Join(", ", docs.Select(Path.GetFileName))}), " +
                      $"{points} line mappings, {embedded} embedded sources");
}
return 0;
