# The PS5 kernel as an RPM: the kernel, its modules (the IW620 Wi-Fi driver in extra/) and the headers out-of-tree
# modules build against, all in /usr/lib/modules/<kver>. Packaged from what builder/build.sh staged; nothing is
# compiled here. Its user-space helpers are the image's (image/features).
%global debug_package %{nil}
%global _build_id_links none
%global __os_install_post %{nil}
%global __strip /bin/true

Name:           linux-ps5
Version:        %{ver}
Release:        %{rel}
Summary:        PS5 Linux kernel %{kver} (kernel, modules, headers)
License:        GPL-2.0-only
URL:            https://github.com/VivaLaVent/ps5-bazzite-deck
ExclusiveArch:  x86_64
AutoReqProv:    no

Provides:       kernel = %{ver}
Provides:       kernel-core = %{ver}
Provides:       kernel-modules = %{ver}
Provides:       kernel-devel = %{ver}

%description
Linux kernel %{kver} with the PlayStation 5 patches of ps5-bazzite-deck (kernel/patches/series).

%install
cp -a %{stagedir}/. %{buildroot}/

%files
/usr/lib/modules/%{kver}
%if 0%{?legacy_etc}
# Only for testing a kernel on an image whose kernel package still owned these (up to v3.5.12): replacing that
# package must not remove them (kernel/build.sh LEGACY_ETC=1)
%config(noreplace) /etc/modprobe.d/moal.conf
%config(noreplace) /etc/modules-load.d/moal
/etc/systemd/system/ps5-stage-firmware.service
/etc/systemd/system/ps5-bt-quiet.service
/etc/systemd/system/sysinit.target.wants/ps5-stage-firmware.service
/etc/systemd/system/multi-user.target.wants/ps5-bt-quiet.service
%endif

%post
depmod -a %{kver} || true
