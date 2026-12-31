# RADV patches

Applied in order on Mesa 26.3.3 (`pins.env`, the `mesa-26.3.3` tag of a GitHub mirror of gitlab.freedesktop.org/mesa/mesa) with DirectMesh (below):

- `0001` to `0003`: Terra's Mesa patches, as in Bazzite's `mesa-vulkan-drivers` (OpenGamingCollective/mesa)
- `0004`: RADV support for the PS5 Pro's int8 matrix instructions and its compute queue, Borchev/mesa_viola_support @ 7da6e50 (MIT)
- `0005`: the compute queue on the base PS5 and Slim too, after DryhoppedIPA's BC-250 finding (bc250-gfx1013-fix)
- `0006`: GFX1013 RADV tuning on system RADV (32B GDDR6 DCC min block size, 12-param NGG culling threshold), with DirectMesh on or off
- `0007`: gamescope's output images are on the BO list of every job. Without it the kernel could leave them unmapped while VRAM was full: GPU page fault at the start of Game Mode
- `0008`: DirectMesh switches itself on for the GPU ids of the original PS5 and Slim, not only the BC-250's
- `0009`: with the unified heap (Red Dead Redemption 2), memory that the CPU can reach is cached system memory, never VRAM, which the CPU can't cache. Without it the game dropped to 38 fps with 2 GB of VRAM. `radv_unified_heap_cached_on_apu=false` off

When Bazzite's Mesa moves to a new version, move `pins.env`, DirectMesh and these patches with it (steps at the end).

## DirectMesh, in the same driver

`../directmesh/bc250-directmesh.patch` is [DirectMesh](https://github.com/lonewolf0622/Mesh-Shaders-for-Rdna-1-) v1.4 (MIT, as
Mesa), which adds `VK_EXT_mesh_shader` to RADV on GFX1013, the chip family of the BC-250 and of the original PS5 and Slim. It
is the BC-250 community's patch for this Mesa version, unchanged, from
[MastaG/linux-cachyos-bc250](https://github.com/MastaG/linux-cachyos-bc250) (file and commit in `pins.env`). `build-radv.sh`
applies it to the plain Mesa source and the patches here on top, so there is one driver, 64- and 32-bit, for gamescope, Steam,
games and desktop programs.

- **When it is on:** by itself where the GPU is one of its chips (`0008`), so not on a PS5 Pro. `RADV_DIRECTMESH=0` switches it
  off for a program, `ps5-directmesh off` for the whole session (user environment generator `60-ps5-directmesh`).
- **With it on**, RADV doesn't offer graphics pipeline library (except to DXVK), shader object, pipeline binary and
  descriptor heap: DirectMesh doesn't support them.
- **v1.4, not the newest:** v1.4.1 is withdrawn upstream for GPU hangs on a BC-250.
- Its source asks for a kernel with the GFX1013 PASID TLB invalidation (ours: `kernel/patches/50-gpu/ps5-amdgpu.patch`) and
  "compute GFXOFF fixes" made for the BC-250; whether the PS5 needs the latter is not known.

### Moving to a new Mesa version

1. Set `MESA_VERSION` and `MESA_COMMIT` in `pins.env`.
2. Take `patches/mesa/0002-bc250-directmesh.patch` for that version from MastaG's repository (`patches/mesa-git` follows
   Mesa's main branch), save it as `../directmesh/bc250-directmesh.patch` and put its commit in `DIRECTMESH_SOURCE`.
3. Build. A patch that no longer fits stops the build and is named. `0004` and `0006` touch the same lines as DirectMesh:
   rebase them on top of it, never the other way round, so that DirectMesh stays unchanged.
