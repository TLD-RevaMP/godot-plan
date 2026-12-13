// RevaMP's native shim for a Godot C# game on Linux (milestone L3): the "doorstop" that gets our .NET code in.
//
//   LD_PRELOAD=/path/librevamp_shim.so REVAMP_BOOT=/path/RevaMPBoot.dll ./game.x86_64
//
// A Godot C# game starts .NET through hostfxr as a component (it never calls hostfxr_run_app), so .NET's own
// DOTNET_STARTUP_HOOKS does not run (tested). Godot looks up hostfxr's functions with dlsym. This library stands in
// front of dlsym: when Godot asks for hostfxr_get_runtime_delegate, it gets ours. Ours calls the real one, and the
// first time Godot gets the "load assembly and get function pointer" delegate, uses it to load RevaMPBoot.dll and
// call RevaMP.Boot.Init, before Godot loads the game's own assembly. Every other dlsym call passes straight through.
//
// Build: cc -shared -fPIC -O2 -o librevamp_shim.so shim.c -ldl
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int (*get_delegate_fn)(void *handle, int type, void **delegate);
typedef int (*load_and_get_fn)(const char *assembly_path, const char *type_name, const char *method_name,
                               const char *delegate_type_name, void *reserved, void **delegate);
typedef void (*init_fn)(void);

enum { HDT_LOAD_ASSEMBLY_AND_GET_FUNCTION_POINTER = 5 };
#define UNMANAGEDCALLERSONLY_METHOD ((const char *)-1)

static void *(*real_dlsym)(void *, const char *) = NULL;
static get_delegate_fn real_get_delegate = NULL;
static int booted = 0;

static void say(const char *msg) { fprintf(stderr, "[revamp-shim] %s\n", msg); }

static void find_real_dlsym(void) {
    if (real_dlsym) return;
    real_dlsym = (void *(*)(void *, const char *))dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.34");
    if (!real_dlsym) real_dlsym = (void *(*)(void *, const char *))dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.2.5");
}

static int our_get_delegate(void *handle, int type, void **delegate) {
    int rc = real_get_delegate(handle, type, delegate);
    if (rc != 0 || booted || type != HDT_LOAD_ASSEMBLY_AND_GET_FUNCTION_POINTER || !*delegate) return rc;
    booted = 1;
    const char *boot = getenv("REVAMP_BOOT");
    if (!boot || !*boot) {
        say("REVAMP_BOOT is not set, nothing to load");
        return rc;
    }
    void *init = NULL;
    int r = ((load_and_get_fn)*delegate)(boot, "RevaMP.Boot, RevaMPBoot", "Init", UNMANAGEDCALLERSONLY_METHOD, NULL,
                                         &init);
    if (r != 0 || !init) {
        char msg[512];
        snprintf(msg, sizeof msg, "could not load %s (0x%x)", boot, (unsigned)r);
        say(msg);
        return rc;
    }
    say("boot assembly loaded, starting it");
    ((init_fn)init)();
    return rc;
}

void *dlsym(void *handle, const char *name) {
    find_real_dlsym();
    void *p = real_dlsym(handle, name);
    if (p && strcmp(name, "hostfxr_get_runtime_delegate") == 0) {
        real_get_delegate = (get_delegate_fn)p;
        return (void *)our_get_delegate;
    }
    return p;
}
