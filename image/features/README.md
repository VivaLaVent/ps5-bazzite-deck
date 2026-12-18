# Image features

The PS5 files of the image, one folder per feature. `build_files/build.sh` copies each `files/` over the image's
`/` and enables the units listed in `units`. One image serves every console: a file that only matters on some models
checks the model when it runs, with `/usr/libexec/ps5/model.sh` (`ps5_model`, `ps5_is_oberon`, `ps5_is_pro`), which
reads the kernel's `/sys/firmware/ps5` and falls back to the GPU's PCI ID on older kernels.

| Feature | What it does | Models |
|---|---|---|
| `base` | the model library, rescue and emergency shells, firmware staging order, sshd and extra gettys | all |
| `boot` | the boot partition (`/boot/efi`, `/dev/ps5-boot`), kernel arguments and their restore, the initramfs modules (loader dumps, ostree path, rollback), boot success marker | all |
| `updates` | bootc sync to the boot partition, Steam's OS update channel, the image signing key | all |
| `install` | first boot settings, root partition growth, swap file, SELinux relabel | all (Pro: old GPU limit removed once) |
| `reboot` | warm reboot into Linux with kexec, reboot to the PS5 system | all |
| `power` | `ps5-perf` and the Oberon power settings, clock-gating check, USB runtime power policy | Oberon (original, revised); Pro boost only on the Pro |
| `graphics` | DirectMesh, the mesh-shader RADV, as the session's Vulkan driver | Oberon |
| `session` | Game Mode session hooks, autologin clock fix | all |
| `bluetooth` | IW620, MediaTek and Pro Bluetooth: controller import, connectable mode, revive, the Pro's own address | all (Pro address only on the Pro) |
| `wifi` | IW620 Wi-Fi driver options, NetworkManager settings, repair service | all |

A new feature is a new folder with `files/` and, if it has units to enable, a `units` file: `build.sh` needs no change.
