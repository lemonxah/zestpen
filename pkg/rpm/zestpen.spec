%global debug_package %{nil}

Name:           zestpen
Version:        1.1.0
Release:        1%{?dist}
Summary:        Use an Android tablet as a pen display

License:        MIT
URL:            https://github.com/lemonxah/zestpen
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  rust >= 1.88
BuildRequires:  cargo >= 1.88
BuildRequires:  clang
BuildRequires:  pkgconf-pkg-config
BuildRequires:  pipewire-devel
BuildRequires:  gstreamer1-devel
BuildRequires:  gstreamer1-plugins-base-devel

Requires:       pipewire
Requires:       xdg-desktop-portal
Requires:       avahi
Requires:       avahi-tools
Requires:       gstreamer1-plugins-base
Requires:       libglvnd-egl
Requires:       libwayland-client
Requires:       libwayland-egl
Requires:       libxkbcommon
Recommends:     gstreamer1-plugin-openh264
Recommends:     gstreamer1-plugins-bad-free
Recommends:     gstreamer1-plugins-ugly

%description
ZestPen streams your screen to an Android tablet over Wi-Fi and sends the
tablet's pen back as a graphics tablet with pressure, tilt and hover. This
package is the server; the tablet needs the ZestPen Android app.

%prep
%autosetup

%build
export CARGO_TARGET_DIR=target
cargo build --release --locked --bin zestpen-server

%install
install -Dm755 target/release/zestpen-server %{buildroot}%{_bindir}/zestpen-server
install -Dm644 pkg/zestpen.desktop %{buildroot}%{_datadir}/applications/zestpen.desktop
install -Dm644 crates/zestpen-server/assets/icon.png %{buildroot}%{_datadir}/icons/hicolor/256x256/apps/zestpen.png
install -Dm644 pkg/60-zestpen.rules %{buildroot}%{_prefix}/lib/udev/rules.d/60-zestpen.rules

%post
modprobe -q uinput >/dev/null 2>&1 || :
udevadm control --reload >/dev/null 2>&1 || :
udevadm trigger --action=change --sysname-match=uinput >/dev/null 2>&1 || :

%files
%license LICENSE
%doc README.md
%{_bindir}/zestpen-server
%{_datadir}/applications/zestpen.desktop
%{_datadir}/icons/hicolor/256x256/apps/zestpen.png
%{_prefix}/lib/udev/rules.d/60-zestpen.rules

%changelog
* Thu Dec 10 2026 Ryno Kotze <lemon.xah@gmail.com> - 1.1.0-1
- First RPM package
