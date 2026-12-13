// RevaMP's shim for a Godot C# game on Windows and under Proton (milestone L3b): the Windows twin of shim.c.
//
// Put this, built as avrt.dll, next to the game's .exe. Godot's Windows executable imports AVRT.dll (Windows'
// multimedia thread priorities, two functions used), which is not a protected system DLL, so Windows loads the copy
// next to the executable first. Under Proton or Wine, also set WINEDLLOVERRIDES="avrt=n,b".
//
// When the game starts, this DLL:
//   1. loads the real avrt.dll from the system folder and passes all its functions through (jump stubs below);
//   2. points the game executable's GetProcAddress import at our own function. Godot looks up the .NET host's
//      functions with GetProcAddress; when it asks for hostfxr_get_runtime_delegate it gets ours, which calls the
//      real one and, the first time Godot gets the "load assembly and get function pointer" delegate, uses it to load
//      RevaMPBoot.dll and call RevaMP.Boot.Init, before Godot loads the game's own assembly.
// RevaMPBoot.dll is taken from %REVAMP_BOOT%, or else from revamp\RevaMPBoot.dll next to the game's .exe.
// It writes what it does to revamp-shim.log next to the game's .exe.
//
// Build: x86_64-w64-mingw32-clang -shared -O2 -o avrt.dll avrt_proxy.c avrt.def
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

// --- 1. pass avrt.dll's functions through ------------------------------------------------------------------------

#define AVRT_EXPORTS(X)                                                                                                 \
    X(AvQuerySystemResponsiveness)                                                                                     \
    X(AvRevertMmThreadCharacteristics)                                                                                 \
    X(AvRtCreateThreadOrderingGroup)                                                                                   \
    X(AvRtCreateThreadOrderingGroupExA)                                                                                \
    X(AvRtCreateThreadOrderingGroupExW)                                                                                \
    X(AvRtDeleteThreadOrderingGroup)                                                                                   \
    X(AvRtJoinThreadOrderingGroup)                                                                                     \
    X(AvRtLeaveThreadOrderingGroup)                                                                                    \
    X(AvRtWaitOnThreadOrderingGroup)                                                                                   \
    X(AvSetMmMaxThreadCharacteristicsA)                                                                                \
    X(AvSetMmMaxThreadCharacteristicsW)                                                                                \
    X(AvSetMmThreadCharacteristicsA)                                                                                   \
    X(AvSetMmThreadCharacteristicsW)                                                                                   \
    X(AvSetMmThreadPriority)

// Each exported function is a jump through a pointer filled in from the real DLL, so any signature passes through.
#define DECLARE(name) void *real_##name;
AVRT_EXPORTS(DECLARE)
#define STUB(name) __asm__(".globl " #name "\n" #name ":\n\tjmp *real_" #name "(%rip)\n");
AVRT_EXPORTS(STUB)

// --- logging -------------------------------------------------------------------------------------------------------

static wchar_t game_dir[MAX_PATH];

static void say(const char *fmt, ...) {
    wchar_t path[MAX_PATH];
    _snwprintf(path, MAX_PATH, L"%lsrevamp-shim.log", game_dir);
    FILE *f = _wfopen(path, L"a");
    va_list ap;
    va_start(ap, fmt);
    if (f) {
        fprintf(f, "[revamp-shim] ");
        vfprintf(f, fmt, ap);
        fprintf(f, "\n");
        fclose(f);
    }
    va_end(ap);
}

// --- 2. the .NET host ----------------------------------------------------------------------------------------------

typedef int (*get_delegate_fn)(void *handle, int type, void **delegate);
typedef int (*load_and_get_fn)(const wchar_t *assembly_path, const wchar_t *type_name, const wchar_t *method_name,
                               const wchar_t *delegate_type_name, void *reserved, void **delegate);
typedef void (*init_fn)(void);
enum { HDT_LOAD_ASSEMBLY_AND_GET_FUNCTION_POINTER = 5 };
#define UNMANAGEDCALLERSONLY_METHOD ((const wchar_t *)-1)

static get_delegate_fn real_get_delegate;
static int booted;

static int our_get_delegate(void *handle, int type, void **delegate) {
    int rc = real_get_delegate(handle, type, delegate);
    if (rc != 0 || booted || type != HDT_LOAD_ASSEMBLY_AND_GET_FUNCTION_POINTER || !*delegate) return rc;
    booted = 1;
    wchar_t boot[MAX_PATH];
    if (!GetEnvironmentVariableW(L"REVAMP_BOOT", boot, MAX_PATH))
        _snwprintf(boot, MAX_PATH, L"%lsrevamp\\RevaMPBoot.dll", game_dir);
    void *init = NULL;
    int r = ((load_and_get_fn)*delegate)(boot, L"RevaMP.Boot, RevaMPBoot", L"Init", UNMANAGEDCALLERSONLY_METHOD, NULL,
                                         &init);
    if (r != 0 || !init) {
        say("could not load %ls (0x%x)", boot, (unsigned)r);
        return rc;
    }
    say("boot assembly loaded, starting it");
    ((init_fn)init)();
    return rc;
}

static FARPROC WINAPI our_GetProcAddress(HMODULE module, LPCSTR name) {
    FARPROC p = GetProcAddress(module, name);   // our own import of it is not patched
    if (p && ((ULONG_PTR)name >> 16) && strcmp(name, "hostfxr_get_runtime_delegate") == 0) {
        real_get_delegate = (get_delegate_fn)p;
        say("the game asked for hostfxr_get_runtime_delegate");
        return (FARPROC)our_get_delegate;
    }
    return p;
}

// Points every GetProcAddress entry in the game executable's import table at ours. The loader has filled the
// table in before any DllMain runs.
static int patch_game_imports(void) {
    BYTE *base = (BYTE *)GetModuleHandleW(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_DATA_DIRECTORY dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    int patched = 0;
    for (IMAGE_IMPORT_DESCRIPTOR *imp = (IMAGE_IMPORT_DESCRIPTOR *)(base + dir.VirtualAddress); imp->Name; imp++) {
        IMAGE_THUNK_DATA *names = (IMAGE_THUNK_DATA *)(base + (imp->OriginalFirstThunk ? imp->OriginalFirstThunk
                                                                                       : imp->FirstThunk));
        IMAGE_THUNK_DATA *slots = (IMAGE_THUNK_DATA *)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, slots++) {
            if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
            IMAGE_IMPORT_BY_NAME *by_name = (IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData);
            if (strcmp((const char *)by_name->Name, "GetProcAddress") != 0) continue;
            DWORD old;
            VirtualProtect(&slots->u1.Function, sizeof(void *), PAGE_READWRITE, &old);
            slots->u1.Function = (ULONG_PTR)our_GetProcAddress;
            VirtualProtect(&slots->u1.Function, sizeof(void *), old, &old);
            patched++;
        }
    }
    return patched;
}

BOOL WINAPI DllMain(HINSTANCE self, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason != DLL_PROCESS_ATTACH) return TRUE;
    DisableThreadLibraryCalls(self);
    GetModuleFileNameW(NULL, game_dir, MAX_PATH);
    wchar_t *slash = wcsrchr(game_dir, L'\\');
    if (slash) slash[1] = 0;

    wchar_t path[MAX_PATH];
    GetSystemDirectoryW(path, MAX_PATH);
    wcsncat(path, L"\\avrt.dll", MAX_PATH - wcslen(path) - 1);
    HMODULE real = LoadLibraryW(path);
    int resolved = 0, total = 0;
    if (!real || real == self) {
        say("could not load the real avrt.dll from %ls", path);
    } else {
#define RESOLVE(name) real_##name = (void *)GetProcAddress(real, #name); total++; resolved += real_##name != NULL;
        AVRT_EXPORTS(RESOLVE)
    }
    say("passing avrt.dll through (%d of %d functions found); patched %d GetProcAddress import(s) of the game",
        resolved, total, patch_game_imports());
    return TRUE;
}
