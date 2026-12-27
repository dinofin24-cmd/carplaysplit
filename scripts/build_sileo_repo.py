#!/usr/bin/env python3
"""
Builds a complete rootless Sileo / Zebra APT repository for GitHub Pages:
  https://dinofin24-cmd.github.io/CarPlaySplit/
"""
import bz2
import datetime
import gzip
import hashlib
import json
import lzma
import os
import shutil
import subprocess
import sys

REPO_URL = os.environ.get("CPS_REPO_URL", "https://dinofin24-cmd.github.io/CarPlaySplit").rstrip("/")


def hashes_and_size(path: str):
    with open(path, "rb") as f:
        data = f.read()
    return (
        len(data),
        hashlib.md5(data).hexdigest(),
        hashlib.sha1(data).hexdigest(),
        hashlib.sha256(data).hexdigest(),
    )


def read_deb_control(deb_path: str) -> dict:
    raw = subprocess.check_output(["dpkg-deb", "-f", deb_path], text=True, encoding="utf-8")
    fields = {}
    last_key = None
    for line in raw.splitlines():
        if not line.strip():
            continue
        if line[0].isspace() and last_key:
            fields[last_key] += "\n" + line
        elif ":" in line:
            k, v = line.split(":", 1)
            last_key = k.strip()
            fields[last_key] = v.strip()
    return fields


def write_depictions(out_dir: str, main_ver: str, probe_ver: str):
    main_dep = {
        "minVersion": "0.4",
        "class": "DepictionTabView",
        "tintColor": "#1EC68A",
        "tabs": [
            {
                "tabname": "Tính năng",
                "class": "DepictionStackView",
                "views": [
                    {
                        "class": "DepictionSubheaderView",
                        "title": f"CarPlaySplit v{main_ver} — iPhone 11 / 11 Pro Max",
                        "useBoldText": True,
                    },
                    {
                        "class": "DepictionMarkdownView",
                        "markdown": (
                            "**CarPlaySplit** là tweak chia đôi màn hình CarPlay tối ưu riêng cho **iPhone 11 / 11 Pro Max (A13 · 4GB RAM · OLED @3x)** chạy **iOS 26.0.1 · Dopamine 3.0 Rootless**.\n\n"
                            "### Các tính năng đã tinh gọn & tối ưu:\n"
                            "- **Hybrid Split + Dual Split:** Giữ bản đồ CarPlay gốc bên Trái + mở App iPhone bên Phải (nhẹ RAM nhất), hoặc chia đôi 2 App iPhone (`40:60`, `50:50`, `60:40`, `70:30`, kéo vạch giữa, chạm đúp đổi bên).\n"
                            "- **Tối ưu GPU `@3x` & 4GB RAM:** Khóa trần `logicalH <= 680pt`, giới hạn **24 FPS Bản đồ / 30 FPS Media**, tự đóng băng Bản đồ chạy ẩn (**0 FPS + 0% GPS**).\n"
                            "- **Bảo vệ màn OLED 11 Pro Max:** Khóa màn hình đen 0 mW vẫn chạy GPU mượt (`BKSDisplayServicesSetScreenBlanked(0)` sau 1.2s tắt đèn nền), tự giảm độ sáng sau 15s.\n"
                            "- **Âm thanh giữ nút vô-lăng:** Chỉ trộn âm (`Mix + Duck`) trên App Bản đồ để nút Next/Prev/Play-Pause trên vô-lăng hoạt động zin.\n"
                            "- **Fix CarPlay không dây & Camera 360°/lùi:** Gỡ khóa `isCaptured`/AirPlay và tự phát tiếp media sau camera.\n"
                            "- **Cinema 1 màn Full-Screen** kèm nút `← Trở về` + **Bàn phím cảm ứng trên màn xe**.\n"
                            "- **Trang Cài đặt & Copy Báo cáo iOS 26 không cần PC:** Vào *Cài đặt → CarPlaySplit* (hoặc *Cài đặt → Cài đặt chung → CarPlaySplit*)."
                        ),
                    },
                    {"class": "DepictionSeparatorView"},
                    {"class": "DepictionTableTextView", "title": "Phiên bản", "text": main_ver},
                    {"class": "DepictionTableTextView", "title": "Kiến trúc", "text": "Rootless (iphoneos-arm64 · arm64+arm64e)"},
                    {"class": "DepictionTableTextView", "title": "Tối ưu cho", "text": "iPhone 11 / 11 Pro Max (iOS 26.0.1 Dopamine 3.0)"},
                ],
            }
        ],
    }

    probe_dep = {
        "minVersion": "0.4",
        "class": "DepictionTabView",
        "tintColor": "#3098F8",
        "tabs": [
            {
                "tabname": "Chi tiết",
                "class": "DepictionStackView",
                "views": [
                    {
                        "class": "DepictionSubheaderView",
                        "title": f"CarPlayProbe v{probe_ver} — iOS 26 Runtime Inspector",
                        "useBoldText": True,
                    },
                    {
                        "class": "DepictionMarkdownView",
                        "markdown": (
                            "Tweak **chỉ đọc (read-only)** dùng để quét danh sách class/selector thực tế của `SpringBoard` và `CarPlayApp` trên **iOS 26.0.1** "
                            "(lưu báo cáo tại `/var/jb/tmp/carplaysplit_probe_*.txt`).\n\n"
                            "Lưu ý: Từ **CarPlaySplit v0.2.0**, bộ quét Runtime Probe đã được tích hợp sẵn ngay trong *Cài đặt → CarPlaySplit* với nút **1 chạm Sao chép** không cần PC."
                        ),
                    },
                ],
            }
        ],
    }

    with open(os.path.join(out_dir, "depictions", "com.carplaysplit.tweak.json"), "w", encoding="utf-8") as f:
        json.dump(main_dep, f, ensure_ascii=False, indent=2)
    with open(os.path.join(out_dir, "depictions", "com.carplaysplit.probe.json"), "w", encoding="utf-8") as f:
        json.dump(probe_dep, f, ensure_ascii=False, indent=2)


def write_index_html(out_dir: str, cards: list, main_ver: str):
    cards_html = "\n".join(
        f"""<div class="card">
          <div class="row"><strong>{c['name']}</strong> <span class="badge">v{c['version']}</span></div>
          <div class="meta">{c['package']} • {c['arch']} • {c['size_kb']} KB</div>
          <a class="dl" href="debs/{c['filename']}">Tải trực tiếp .deb</a>
        </div>"""
        for c in cards
    )

    html = f"""<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>CarPlaySplit — Kho Sileo Rootless (iOS 26.0.1)</title>
  <style>
    body {{ font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0c121a; color: #eef4fa; margin: 0; padding: 24px 16px; }}
    .wrap {{ max-width: 640px; margin: 0 auto; }}
    .hero {{ background: linear-gradient(145deg, #101b29, #0e2421); border: 1px solid #1ec68a55; border-radius: 20px; padding: 22px; text-align: center; }}
    .hero img {{ width: 76px; height: 76px; border-radius: 18px; margin-bottom: 10px; }}
    h1 {{ margin: 6px 0; font-size: 26px; }}
    p.sub {{ color: #9db4c8; margin: 0 0 18px; font-size: 14px; line-height: 1.5; }}
    .btn {{ display: inline-block; background: #1ec68a; color: #061812; font-weight: 700; text-decoration: none; padding: 12px 20px; border-radius: 12px; margin: 4px; }}
    .btn.alt {{ background: #26394d; color: #eef4fa; }}
    .urlbox {{ margin-top: 14px; background: #080d14; border: 1px solid #24364a; padding: 10px; border-radius: 10px; font-family: ui-monospace, monospace; font-size: 13px; word-break: break-all; color: #67e8f9; }}
    .card {{ background: #121c28; border: 1px solid #233447; border-radius: 14px; padding: 14px 16px; margin-top: 12px; }}
    .row {{ display: flex; justify-content: space-between; align-items: center; }}
    .badge {{ background: #1ec68a22; color: #1ec68a; padding: 2px 8px; border-radius: 8px; font-size: 12px; font-weight: 700; }}
    .meta {{ color: #8da2b8; font-size: 12px; margin: 6px 0 10px; }}
    .dl {{ color: #60a5fa; font-size: 13px; text-decoration: none; font-weight: 600; }}
  </style>
</head>
<body>
  <div class="wrap">
    <div class="hero">
      <img src="CydiaIcon@3x.png" alt="CarPlaySplit" />
      <h1>CarPlaySplit v{main_ver}</h1>
      <p class="sub">Tweak chia đôi màn hình CarPlay (Hybrid + Dual · OLED 0mW · @3x Thermal Optimizer)<br/>Dành cho iPhone 11 / 11 Pro Max · iOS 26.0.1 · Dopamine 3.0 Rootless</p>
      <a class="btn" href="sileo://source/{REPO_URL}/">Thêm vào Sileo</a>
      <a class="btn alt" href="zbra://sources/add/{REPO_URL}/">Thêm vào Zebra</a>
      <div class="urlbox">{REPO_URL}/</div>
    </div>
    {cards_html}
  </div>
</body>
</html>
"""
    with open(os.path.join(out_dir, "index.html"), "w", encoding="utf-8") as f:
        f.write(html)


def main():
    if len(sys.argv) < 4:
        print("Usage: build_sileo_repo.py <debs_dir> <icons_dir> <out_dir>")
        sys.exit(1)

    debs_dir, icons_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
    if os.path.exists(out_dir):
        shutil.rmtree(out_dir)
    os.makedirs(os.path.join(out_dir, "debs"), exist_ok=True)
    os.makedirs(os.path.join(out_dir, "depictions"), exist_ok=True)
    with open(os.path.join(out_dir, ".nojekyll"), "wb") as f:
        f.write(b"")

    for src_name, dst_name in [
        ("icon.png", "CydiaIcon.png"),
        ("icon@2x.png", "CydiaIcon@2x.png"),
        ("HeaderIcon@3x.png", "CydiaIcon@3x.png"),
    ]:
        src_p = os.path.join(icons_dir, src_name)
        if os.path.exists(src_p):
            shutil.copyfile(src_p, os.path.join(out_dir, dst_name))

    deb_files = sorted([f for f in os.listdir(debs_dir) if f.endswith(".deb")])
    if not deb_files:
        raise RuntimeError(f"No .deb files found in {debs_dir}")

    stanzas = []
    cards = []
    main_ver = "0.2.0"
    probe_ver = "0.1.0"

    for deb_name in deb_files:
        src_deb = os.path.join(debs_dir, deb_name)
        dst_deb = os.path.join(out_dir, "debs", deb_name)
        shutil.copyfile(src_deb, dst_deb)

        info = read_deb_control(dst_deb)
        size, md5, sha1, sha256 = hashes_and_size(dst_deb)
        pkg = info.get("Package", "com.carplaysplit.tweak")
        ver = info.get("Version", "0.2.0")
        if pkg == "com.carplaysplit.tweak":
            main_ver = ver
        elif pkg == "com.carplaysplit.probe":
            probe_ver = ver

        ordered = ["Package", "Name", "Version", "Architecture", "Installed-Size", "Depends", "Section", "Maintainer", "Author", "Description"]
        lines = [f"{k}: {info[k]}" for k in ordered if k in info]
        lines.extend([
            f"Filename: debs/{deb_name}",
            f"Size: {size}",
            f"MD5sum: {md5}",
            f"SHA1: {sha1}",
            f"SHA256: {sha256}",
            f"Icon: {REPO_URL}/CydiaIcon@3x.png",
            f"SileoDepiction: {REPO_URL}/depictions/{pkg}.json",
        ])
        stanzas.append("\n".join(lines) + "\n")
        cards.append({
            "package": pkg,
            "name": info.get("Name", pkg),
            "version": ver,
            "arch": info.get("Architecture", "iphoneos-arm64"),
            "filename": deb_name,
            "size_kb": round(size / 1024.0, 1),
        })

    pkg_bytes = "\n".join(stanzas).encode("utf-8")
    with open(os.path.join(out_dir, "Packages"), "wb") as f:
        f.write(pkg_bytes)
    with open(os.path.join(out_dir, "Packages.gz"), "wb") as f:
        f.write(gzip.compress(pkg_bytes, compresslevel=9, mtime=0))
    with open(os.path.join(out_dir, "Packages.bz2"), "wb") as f:
        f.write(bz2.compress(pkg_bytes, compresslevel=9))
    with open(os.path.join(out_dir, "Packages.xz"), "wb") as f:
        f.write(lzma.compress(pkg_bytes, format=lzma.FORMAT_XZ))

    md5_l, sha1_l, sha256_l = [], [], []
    for idx in ["Packages", "Packages.gz", "Packages.bz2", "Packages.xz"]:
        sz, m5, s1, s256 = hashes_and_size(os.path.join(out_dir, idx))
        md5_l.append(f" {m5} {sz:16d} {idx}")
        sha1_l.append(f" {s1} {sz:16d} {idx}")
        sha256_l.append(f" {s256} {sz:16d} {idx}")

    now_utc = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")
    release = (
        "Origin: CarPlaySplit Rootless Repo\n"
        "Label: CarPlaySplit\n"
        "Suite: stable\n"
        "Version: 1.0\n"
        "Codename: ios\n"
        "Architectures: iphoneos-arm64\n"
        "Components: main\n"
        f"Date: {now_utc}\n"
        "Description: Kho Sileo chinh thuc CarPlaySplit (iPhone 11 / 11 Pro Max, iOS 26.0.1 Dopamine 3.0 Rootless)\n"
        "MD5Sum:\n" + "\n".join(md5_l) + "\n"
        "SHA1:\n" + "\n".join(sha1_l) + "\n"
        "SHA256:\n" + "\n".join(sha256_l) + "\n"
    )
    with open(os.path.join(out_dir, "Release"), "w", encoding="utf-8", newline="\n") as f:
        f.write(release)

    featured = {
        "class": "FeaturedBannersView",
        "itemSize": "{296, 148}",
        "itemCornerRadius": 14,
        "banners": [
            {
                "url": f"{REPO_URL}/CydiaIcon@3x.png",
                "title": f"CarPlaySplit v{main_ver} — iPhone 11 Pro Max",
                "package": "com.carplaysplit.tweak",
                "hideShadow": False,
            }
        ],
    }
    with open(os.path.join(out_dir, "sileo-featured.json"), "w", encoding="utf-8") as f:
        json.dump(featured, f, ensure_ascii=False, indent=2)

    write_depictions(out_dir, main_ver, probe_ver)
    write_index_html(out_dir, cards, main_ver)
    print(f"Built Sileo repo cleanly at {out_dir} with {len(cards)} package(s).")


if __name__ == "__main__":
    main()
