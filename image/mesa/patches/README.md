# RADV patches

Applied in order on Mesa 26.3.3 (`pins.env`, the `mesa-26.3.3` tag of a GitHub mirror of gitlab.freedesktop.org/mesa/mesa). One patch (0004) was rebased for 26.3.2's new `msrtss` bitfield:

- `0001` to `0003`: Terra's Mesa patches, as in Bazzite's `mesa-vulkan-drivers` (OpenGamingCollective/mesa)
- `0004`: RADV support for the PS5 Pro's int8 matrix instructions and its compute queue, Borchev/mesa_viola_support @ 7da6e50 (MIT)
- `0005`: the compute queue on the base PS5 and Slim too, after DryhoppedIPA's BC-250 finding (bc250-gfx1013-fix)
- `0006`: GFX1013 RADV tuning on system RADV (32B GDDR6 DCC min block size, 12-param NGG culling threshold, skip `is_local` BOs in `radv_amdgpu_cs_add_buffer`)
- `0007`: gamescope's output images are on the BO list of every job. Without it the kernel could leave them unmapped while VRAM was full: GPU page fault at the start of Game Mode

When Bazzite's Mesa moves to a new version, move `pins.env` and these patches with it.

## DirectMesh, the second driver

`build-radv.sh` also builds [DirectMesh](https://github.com/lonewolf0622/Mesh-Shaders-for-Rdna-1-) (MIT, as Mesa), which adds
`VK_EXT_mesh_shader` to RADV on GFX1013, the chip family of the BC-250 and of the original PS5 and Slim. It is built from
its own tree at the commit in `pins.env` (Mesa 26.2.1 with its changes), with `0001` to `0003`, `0007` and `../directmesh/`, and
installed beside the system driver in `/usr/lib64/directmesh/`. From v3.0 it is the Vulkan driver of Steam, 64-bit games and desktop programs on the original PS5 and Slim, not of gamescope in Game Mode, which uses the system driver (#78, `sessions.d/steam`; user environment generator `60-ps5-directmesh`; `ps5-directmesh on|off|status`, `--system` per program).

- **Not merged into the system driver:** its patch doesn't apply to the system driver's Mesa, and it changes how
  every GFX1013 draw is submitted and where buffers go, with or without Mesh shaders.
- **v1.4, not the newest:** v1.4.1 is withdrawn upstream for GPU hangs on a BC-250. Move the pin only to a version its
  author's installer uses.
- **Mesa's later fixes don't reach it by themselves:** `../directmesh/0002` is 26.3.3's fix for random GPU hangs. Look through
  RADV's part of each new Mesa version for GFX10 fixes that this tree needs too.
- `0004` isn't applied (PS5 Pro only, a chip DirectMesh doesn't cover), nor `0005` (DirectMesh opens the compute queue itself, so `AMD_PS5_COMPUTE_QUEUE=0` has no effect on it: users combine it with `ps5-directmesh --system`).
- Its source asks for a kernel with the GFX1013 PASID TLB invalidation (ours: `kernel/patches/50-gpu/ps5-amdgpu.patch`) and "compute GFXOFF
  fixes" made for the BC-250; whether the PS5 needs the latter is not known.
