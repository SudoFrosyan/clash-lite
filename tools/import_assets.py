#!/usr/bin/env python3
"""Copies card art from the big assets folder into the Android project.

    python3 tools/import_assets.py --src /path/to/resources

--src   folder that contains cr/  (or the cr/ folder itself)
--dst   where to put card_<id>.png   (default: android/app/src/main/res/drawable-nodpi)
--size  longest side in pixels after resizing (default 256, needs Pillow: pip install pillow)
--webp  write .webp instead of .png (smaller APK, needs Pillow)
--extra extra folder(s) with newer pictures; checked FIRST. File names are matched to card
        ids ignoring case and separators (Royal-Hogs.png, royal_hogs.PNG, RoyalHogs.png ...)
--dry-run  only print what would be copied

Priority for every card:  --extra folders  >  card-gen/0.5  >  0.4  >  0.3  >  0.2  >  0.1  >  fan_kit/cards
so a card present in a newer version always wins over the older one.
Cards without any picture are listed at the end and are drawn with a letter in the game.
"""
import argparse
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CARDS_KT = os.path.join(HERE, "..", "android", "app", "src", "main", "java", "com", "example", "clash", "Cards.kt")
DEFAULT_DST = os.path.join(HERE, "..", "android", "app", "src", "main", "res", "drawable-nodpi")
EXTS = (".png", ".webp", ".jpg", ".jpeg")

# card id -> other names the picture may have in the asset pack
ALIASES = {
    "fire_spirit": ["fire-spirits"],  # the pack only has the old 3-spirit card
}
# ids whose picture is only a stand-in (reported as "approx")
APPROX = {"fire_spirit"}


def norm(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def read_ids():
    text = open(CARDS_KT, encoding="utf-8").read()
    ids = re.findall(r'^\s+"(\w+)"', text, re.M)
    if not ids:
        sys.exit("can't read card ids from " + CARDS_KT)
    return ids


def version_key(v):
    return tuple(int(x) for x in v.split("."))


def index_dir(path):
    """normalized name -> full path for every picture in the folder"""
    out = {}
    if not os.path.isdir(path):
        return out
    for f in sorted(os.listdir(path)):
        base, ext = os.path.splitext(f)
        if ext.lower() in EXTS:
            out.setdefault(norm(base), os.path.join(path, f))
    return out


def find_cr(src):
    for cand in (os.path.join(src, "cr"), src):
        if os.path.isdir(os.path.join(cand, "card-gen")):
            return cand
    sys.exit("no card-gen folder under " + src + " (pass the folder that contains cr/)")


def build_sources(src, extras):
    sources = []  # (label, {norm: path}), highest priority first
    for i, e in enumerate(extras):
        sources.append(("extra:" + e, index_dir(e)))
    cr = find_cr(src)
    cg = os.path.join(cr, "card-gen")
    versions = sorted((d for d in os.listdir(cg) if re.fullmatch(r"\d+\.\d+", d)), key=version_key, reverse=True)
    for v in versions:
        for sub in ("card-png", "img-png"):  # img-png only exists in 0.1
            p = os.path.join(cg, v, sub)
            if os.path.isdir(p):
                sources.append(("card-gen/%s/%s" % (v, sub), index_dir(p)))
                break
    sources.append(("fan_kit/cards", index_dir(os.path.join(cr, "fan_kit", "cards"))))
    return sources


def save(srcfile, dstfile, size, webp):
    try:
        from PIL import Image
    except ImportError:
        Image = None
    if Image is None:
        if webp:
            sys.exit("--webp needs Pillow:  pip install pillow")
        shutil.copyfile(srcfile, dstfile)
        return False
    im = Image.open(srcfile).convert("RGBA")
    if max(im.size) > size:
        im.thumbnail((size, size), Image.LANCZOS)
    if webp:
        im.save(dstfile, "WEBP", quality=90, method=6)
    else:
        im.save(dstfile, "PNG", optimize=True)
    return True


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--src", required=True)
    ap.add_argument("--dst", default=DEFAULT_DST)
    ap.add_argument("--size", type=int, default=256)
    ap.add_argument("--webp", action="store_true")
    ap.add_argument("--extra", action="append", default=[])
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--report", default=os.path.join(HERE, "assets_report.txt"))
    a = ap.parse_args()

    ids = read_ids()
    sources = build_sources(a.src, a.extra)
    ext = ".webp" if a.webp else ".png"
    if not a.dry_run:
        os.makedirs(a.dst, exist_ok=True)

    lines, found, approx, missing = [], 0, 0, []
    resized = True
    for cid in ids:
        names = [norm(cid)] + [norm(x) for x in ALIASES.get(cid, [])]
        hit = None
        for label, idx in sources:
            for n in names:
                if n in idx:
                    hit = (label, idx[n], n != names[0])
                    break
            if hit:
                break
        if not hit:
            missing.append(cid)
            lines.append("MISSING  %-20s" % cid)
            continue
        label, path, via_alias = hit
        status = "approx" if (cid in APPROX and via_alias) else "ok"
        found += 1
        approx += status == "approx"
        lines.append("%-8s %-20s %s  <- %s" % (status.upper(), cid, label, os.path.basename(path)))
        if not a.dry_run:
            for old in EXTS:  # never leave two files with the same resource name
                p = os.path.join(a.dst, "card_%s%s" % (cid, old))
                if os.path.exists(p):
                    os.remove(p)
            resized = save(path, os.path.join(a.dst, "card_%s%s" % (cid, ext)), a.size, a.webp) and resized

    summary = "%d cards: %d with art (%d approx), %d without" % (len(ids), found, approx, len(missing))
    text = "\n".join(lines) + "\n\n" + summary + "\n"
    if missing:
        text += "No picture for: " + ", ".join(missing) + "\n"
        text += "Put newer pictures in a folder and run again with  --extra that_folder\n"
    print(text)
    if not a.dry_run:
        with open(a.report, "w", encoding="utf-8") as f:
            f.write(text)
        if not resized:
            print("NOTE: Pillow is not installed, files were copied at full size (APK will be huge).")
            print("      pip install pillow   and run again to shrink them to --size px.")


if __name__ == "__main__":
    main()
