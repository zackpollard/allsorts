#!/usr/bin/env python3
"""Makes every file with the icon of the app from tool/icon.json, which has its shape and its colours. The first of the
colours are the ones that the app comes with. The name there is "Everyfin" in Figtree Bold, as a path: its capitals are
35 high and stand on 0.

  tool/make_icons.py          after a change of that file or of this one. It needs rsvg-convert
  tool/make_icons.py --check  says which files are out of date, and needs nothing. tool/check.sh does that
"""
import hashlib, json, math, pathlib, re, struct, subprocess, sys, zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLIENT = ROOT / "apps/client"
SIZE = 512  # The square that the shape is drawn in.
CORNER = 112
# What Windows asks for between 100 and 250 per cent, from the title of a window to the desktop.
WINDOWS_SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
MADE = "Made by tool/make_icons.py."


def snake(name):
    return re.sub("([A-Z])", r"_\1", name).lower()


def write_number(number):
    return f"{number:.2f}".rstrip("0").rstrip(".")


# A path is a list of its commands, each with a letter and the points that follow it.
def read_path(text):
    path = []
    for letter, numbers in re.findall("([MCLZ])([^MCLZ]*)", text):
        numbers = [float(number) for number in re.findall(r"-?[\d.]+", numbers)]
        points = list(zip(numbers[::2], numbers[1::2]))
        steps = [points[start : start + 3] for start in range(0, len(points), 3)] if letter == "C" else [points]
        path += [(letter, step) for step in steps]
    return path


def write_path(path):
    return "".join(letter + " ".join(f"{write_number(x)} {write_number(y)}" for x, y in points) for letter, points in path)


def move(path, scale=1, by=(0, 0)):
    return [(letter, [(x * scale + by[0], y * scale + by[1]) for x, y in points]) for letter, points in path]


def flatten(path, steps=24):
    """The points along a path."""
    points = []
    for letter, ends in path:
        if letter == "C":
            start = points[-1]
            for step in range(1, steps + 1):
                t = step / steps
                parts = [(1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t**3]
                points.append(tuple(sum(part * point[axis] for part, point in zip(parts, [start, *ends])) for axis in (0, 1)))
        else:
            points += ends
    return points


class Shape:
    def __init__(self, source):
        fin = read_path(source["fin"]["path"])
        x, y = source["fin"]["anchor"]
        self.fins = {}
        for name, place in source["fin"]["places"].items():
            scale, at = place["scale"], place["at"]
            self.fins[f"{name}Fin"] = move(fin, scale, (at[0] - x * scale, at[1] - y * scale))
        self.edges = {f"{name}Wave": read_path(edge) for name, edge in source["waves"].items()}

    def wave(self, name, repeats=0, bottom=SIZE):
        """Down to the bottom, and going on for some of its lengths on both sides."""
        edge = self.edges[name]
        fall = edge[-1][1][-1][1] - edge[0][1][0][1]
        rows = [move(edge, by=(SIZE * turn, fall * turn)) for turn in range(-repeats, repeats + 1)]
        path = rows[0] + [step for row in rows[1:] for step in row[1:]]
        left, right = path[0][1][0][0], path[-1][1][-1][0]
        return [*path, ("L", [(right, bottom)]), ("L", [(left, bottom)]), ("Z", [])]

    def parts(self, **reach):
        """From the back to the front, by the names of their colours."""
        return self.fins | {name: self.wave(name, **reach) for name in self.edges}


SOURCE = json.loads((ROOT / "tool/icon.json").read_text())
SHAPE = Shape(SOURCE)
COLOURS = SOURCE["colours"]
FIRST = next(iter(COLOURS))
# Launchers show the middle of an icon and move the rest about, so there is more of the waves than anybody sees.
WIDE = SHAPE.parts(repeats=1, bottom=SIZE * 1.25)


# The clearance between two things that have the same colour.
GAP = 14


def widen(points):
    """The same line, this much further out."""
    wider = []
    for index, (x, y) in enumerate(points):
        (left, top), (right, bottom) = points[max(0, index - 1)], points[min(len(points) - 1, index + 1)]
        length = math.hypot(right - left, bottom - top)
        wider.append((x + (bottom - top) / length * GAP, y - (right - left) / length * GAP))
    return wider


def find_height(line, x):
    for (left, top), (right, bottom) in zip(line, line[1:]):
        if left <= x <= right:
            return top + (bottom - top) * (x - left) / (right - left)
    raise ValueError(f"The line does not reach {x}")


def keep_above(points, line):
    """What a line that ends in the water shows of itself, this much above it."""
    is_out = lambda point: point[1] < find_height(line, point[0]) - GAP
    kept = []
    for here, there in zip(points, points[1:]):
        if is_out(here) != is_out(there):
            for _ in range(20):
                middle = tuple(sum(pair) / 2 for pair in zip(here, there))
                here, there = (middle, there) if is_out(middle) == is_out(here) else (here, middle)
            kept.append(here)
        elif is_out(there):
            kept.append(there)
    return kept


def write_outline(points):
    return write_path([("M", points[:1]), *(("L", [point]) for point in points[1:]), ("Z", [])])


def draw_one_colour():
    """Every part for itself, for launchers that paint all of them in the same colour."""
    front, deep = (flatten(SHAPE.wave(name, repeats=1)[:-3]) for name in SHAPE.edges)
    fins = [flatten(fin[:-1]) for fin in SHAPE.fins.values()]
    parts = []
    for fin, inner in zip(fins, [*fins[1:], []]):
        parts.append(keep_above(fin, front) + keep_above(widen(inner), front)[::-1])
    parts.append(front + [(x, y - GAP) for x, y in reversed(deep)])
    return [write_outline(part) for part in parts] + [write_path(WIDE["deepWave"])]


def write_svg(colours, margin=0):
    parts = "".join(
        f'\n    <path d="{write_path(path)}" fill="{colours[name]}"/>' for name, path in SHAPE.parts().items()
    )
    whole = SIZE + 2 * margin
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="{-margin} {-margin} {whole} {whole}">
  <!-- {MADE} -->
  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{colours["skyTop"]}"/><stop offset="1" stop-color="{colours["skyBottom"]}"/></linearGradient>
    <clipPath id="tile"><rect width="{SIZE}" height="{SIZE}" rx="{CORNER}"/></clipPath>
  </defs>
  <g clip-path="url(#tile)">
    <rect width="{SIZE}" height="{SIZE}" fill="url(#sky)"/>{parts}
  </g>
</svg>
"""


# The pages of the app.
BACKGROUND = "#" + re.search(r"ground = 0x(\w{6});", (CLIENT / "lib/theme.dart").read_text())[1]


def write_start(colours, width=1920, height=1080, icon=270):
    """What an LG TV shows until the app has drawn its first page."""
    shape = write_svg(colours).replace("<svg ", f'<svg x="{(width - icon) // 2}" y="{(height - icon) // 2}" width="{icon}" height="{icon}" ')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}">
<rect width="{width}" height="{height}" fill="{BACKGROUND}"/>
{shape}</svg>
"""


# Android.
RESOURCES = CLIENT / "android/app/src/main/res"
SPACE = 'xmlns:android="http://schemas.android.com/apk/res/android"'
INLINE = 'xmlns:aapt="http://schemas.android.com/aapt"'
# An icon that a launcher cuts out itself has a quarter more on each side of what is in sight.
MARGIN = SIZE // 4
# Where the shape is in an icon with the name of the app below it, and in the banner beside it.
ABOVE_NAME = {"scale": 0.84, "by": (41, -15)}
BESIDE_NAME = {"scale": 0.36, "by": (-14, 5)}


def write_xml(body):
    return f'<?xml version="1.0" encoding="utf-8"?>\n<!-- {MADE} -->\n{body}\n'


def write_sky(colours, width, height, margin=0):
    return f"""<path android:pathData="M{-margin} {-margin}H{width + margin}V{height + margin}H{-margin}Z">
    <aapt:attr name="android:fillColor">
        <gradient android:type="linear" android:startX="0" android:startY="0" android:endX="0" android:endY="{height}" android:startColor="{colours["skyTop"]}" android:endColor="{colours["skyBottom"]}"/>
    </aapt:attr>
</path>"""


def indent(text, levels=1):
    return "\n".join("    " * levels + line for line in text.splitlines())


def group(body, scale=1, by=(0, 0)):
    x, y = by
    size = f' android:scaleX="{scale}" android:scaleY="{scale}"' if scale != 1 else ""
    return f'<group android:translateX="{x}" android:translateY="{y}"{size}>\n{indent(body)}\n</group>'


def write_vector(body, width, height, view=None):
    seen, up = view or (width, height)
    return f"""<vector {SPACE} {INLINE} android:width="{width}dp" android:height="{height}dp" android:viewportWidth="{seen}" android:viewportHeight="{up}">
{indent(body)}
</vector>"""


def write_parts(colours):
    return "\n".join(
        f'<path android:fillColor="{colours[name]}" android:pathData="@string/{snake(name)}_drawn"/>' for name in WIDE
    )


def write_name(colour):
    return f'<path android:fillColor="{colour}" android:pathData="@string/name_drawn"/>'


def write_named(colours):
    return group(write_parts(colours), **ABOVE_NAME) + "\n" + group(write_name("#ffffff"), 2.08, (61.6, 391))


def write_tile(body, colours):
    """For Android 7, where an icon has a shape of its own."""
    side = SIZE - 2 * CORNER
    bend = lambda x, y: f"a{CORNER} {CORNER} 0 0 1 {x} {y}"
    corners = f"M{CORNER} 0h{side}{bend(CORNER, CORNER)}v{side}{bend(-CORNER, CORNER)}h{-side}{bend(-CORNER, -CORNER)}v{-side}{bend(CORNER, -CORNER)}Z"
    clip = f'<clip-path android:pathData="{corners}"/>'
    return write_xml(write_vector(f"{clip}\n{write_sky(colours, SIZE, SIZE)}\n{body}", 108, 108, (SIZE, SIZE)))


def write_layers(body, colours, more=""):
    """For launchers that cut out the shape themselves, and move the layers against each other."""
    layers = {"background": write_sky(colours, SIZE, SIZE, MARGIN), "foreground": body}
    seen = (SIZE + 2 * MARGIN,) * 2
    parts = "\n".join(
        f"""<{layer}>
    <aapt:attr name="android:drawable">
{indent(write_vector(group(content, by=(MARGIN, MARGIN)), 108, 108, seen).replace(f" {SPACE} {INLINE}", ""), 2)}
    </aapt:attr>
</{layer}>"""
        for layer, content in layers.items()
    )
    return write_xml(f"<adaptive-icon {SPACE} {INLINE}>\n{indent(parts + more)}\n</adaptive-icon>")


def write_banner(colours):
    """The start page of a TV has a place this wide for an app."""
    sign = group(write_parts(colours), **BESIDE_NAME)
    name = group(write_name(colours["name"]), 0.76, (150, 96))
    return write_xml(write_vector(f"{write_sky(colours, 320, 180)}\n{sign}\n{name}", 320, 180))


def make_android():
    paths = {name: write_path(path) for name, path in WIDE.items()} | {"name": SOURCE["name"]}
    drawn = "\n".join(
        f'    <string name="{snake(name)}_drawn" translatable="false">{path}</string>' for name, path in paths.items()
    )
    yield "values/icon_drawn.xml", write_xml(f"<resources>\n{drawn}\n</resources>")
    parts = "\n".join(f'<path android:fillColor="#ffffff" android:pathData="{part}"/>' for part in draw_one_colour())
    seen = (SIZE + 2 * MARGIN,) * 2
    yield "drawable/icon_one_colour.xml", write_xml(write_vector(group(parts, by=(MARGIN, MARGIN)), 108, 108, seen).replace(f" {INLINE}", ""))
    one_colour = '\n<monochrome android:drawable="@drawable/icon_one_colour"/>'
    for name, colours in COLOURS.items():
        plain, named = write_parts(colours), write_named(colours)
        yield f"drawable/icon_{snake(name)}.xml", write_tile(plain, colours)
        yield f"drawable-v26/icon_{snake(name)}.xml", write_layers(plain, colours, one_colour)
        # On a TV the name stands in the icon, because a Fire TV and a Google TV show nothing else of an app. The kind of
        # device counts more than the version: without the second file a TV would take the icon for Android 7.
        yield f"drawable-television/icon_{snake(name)}.xml", write_tile(named, colours)
        yield f"drawable-television-v26/icon_{snake(name)}.xml", write_layers(named, colours)
        yield f"drawable/banner_{snake(name)}.xml", write_banner(colours)


# Apple. macOS and iOS cut out the shape, and shade and tint each layer.
def write_solid(colour):
    return "srgb:" + ",".join(f"{int(colour[start : start + 2], 16) / 255:.5f}" for start in (1, 3, 5)) + ",1.00000"


# An icon in the Dock takes 824 of 1024 points, and the rest is for its shadow.
MAC_MARGIN = 62
# How bright each part is where the system paints icons in a colour of its own. Some have a fin as dark as the sky.
BRIGHTNESS = {"largeFin": 0.45, "middleFin": 0.7, "smallFin": 1, "frontWave": 0.35, "deepWave": 0.2}


def write_apple(colours):
    sky = {
        "linear-gradient": [write_solid(colours["skyTop"]), write_solid(colours["skyBottom"])],
        "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}},
    }
    layers = [
        {
            "fill-specializations": [
                {"value": {"solid": write_solid(colours[name])}},
                {"appearance": "tinted", "value": {"solid": f"extended-gray:{BRIGHTNESS[name]:.5f},1.00000"}},
            ],
            "glass": False,
            "image-name": f"{snake(name)}.svg",
            "name": snake(name).replace("_", " "),
        }
        for name in reversed(SHAPE.parts())
    ]
    group = {
        "layers": layers,
        "shadow": {"kind": "neutral", "opacity": 0.5},
        "translucency": {"enabled": False, "value": 0.5},
    }
    icon = {
        "fill-specializations": [{"value": sky}, {"appearance": "dark", "value": sky}],
        "groups": [group],
        "supported-platforms": {"squares": "shared"},
    }
    return json.dumps(icon, indent=2) + "\n"


def make_apple():
    for name, colours in COLOURS.items():
        folder = "AppIcon.icon" if name == FIRST else f"AppIcon-{name}.icon"
        yield f"{folder}/icon.json", write_apple(colours)
        for part, path in SHAPE.parts().items():
            drawn = f'<path d="{write_path(path)}"/>'
            yield f"{folder}/Assets/{snake(part)}.svg", (
                f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 {SIZE} {SIZE}">{drawn}</svg>\n'
            )


# The app itself, which draws them for whoever chooses one.
def write_dart_path(path):
    lines = []
    for letter, points in path:
        numbers = ", ".join(write_number(number) for point in points for number in point)
        lines.append({"M": f"..moveTo({numbers})", "L": f"..lineTo({numbers})", "C": f"..cubicTo({numbers})", "Z": "..close()"}[letter])
    return "Path()\n" + "\n".join(f"  {line}" for line in lines)


def write_dart():
    parts = SHAPE.parts()
    names = ["skyTop", "skyBottom", *parts]
    colours = ",\n".join(
        f"  {name}(\n" + "".join(f"    {part}: Color(0xFF{colours[part][1:].upper()}),\n" for part in names) + "  )"
        for name, colours in COLOURS.items()
    )
    return f"""// {MADE}
import 'dart:ui';

/// The icon of the app in each of its colours, beginning with the ones that it comes with.
enum AppIcon {{
{colours};

  const AppIcon({{
""" + "".join(f"    required this.{name},\n" for name in names) + """  });

  final Color skyTop;
  final Color skyBottom;
""" + "".join(f"  final Color {name};\n" for name in parts) + f"""}}

/// The square that the parts of the icon are drawn in, and how round its corners are.
const appIconSize = {SIZE}.0;
const appIconCorner = {CORNER}.0;

/// The parts of the icon, from the back to the front.
final appIconParts = <(Path, Color Function(AppIcon icon))>[
""" + "".join(
        f"  (\n{indent(write_dart_path(path))},\n    (icon) => icon.{name},\n  ),\n" for name, path in parts.items()
    ) + "];\n"


# Pictures. Each has a line in it with what it was made from, because no two versions of a program draw exactly the same.
def write_chunk(kind, content):
    return struct.pack(">I", len(content)) + kind + content + struct.pack(">I", zlib.crc32(kind + content))


def sign(svg, size):
    return write_chunk(b"tEXt", b"Source\0" + hashlib.sha256(f"{size} {svg}".encode()).hexdigest().encode())


def draw(svg, size):
    command = ["rsvg-convert", "-w", str(size)]
    picture = subprocess.run(command, input=svg.encode(), check=True, capture_output=True).stdout
    # Before the last twelve bytes, which are its end.
    return picture[:-12] + sign(svg, size) + picture[-12:]


def make_windows_icon(svg):
    pictures = [draw(svg, size) for size in WINDOWS_SIZES]
    entries, offset = b"", 6 + 16 * len(pictures)
    for size, picture in zip(WINDOWS_SIZES, pictures):
        side = size % 256  # 256 is written as 0
        entries += struct.pack("<BBBBHHII", side, side, 0, 0, 1, 32, len(picture), offset)
        offset += len(picture)
    return struct.pack("<HHH", 0, 1, len(pictures)) + entries + b"".join(pictures)


def find_texts():
    """Every file of text, by its place."""
    yield ROOT / "docs/icon.svg", write_svg(COLOURS[FIRST])
    yield ROOT / "site/public/icon.svg", write_svg(COLOURS[FIRST])
    for name, colours in COLOURS.items():
        if name != FIRST:
            yield CLIENT / f"linux/icons/{name}.svg", write_svg(colours)
            yield CLIENT / f"macos/Runner/Icons/{name}.svg", write_svg(colours, MAC_MARGIN)
    for name, text in make_android():
        yield RESOURCES / name, text
    for name, text in make_apple():
        yield CLIENT / "apple/icons" / name, text
    yield CLIENT / "lib/app_icon.dart", write_dart()


def find_pictures():
    """Every file with pictures, by its place: what it is made from, the sizes in it, and what makes it."""
    yield CLIENT / "tizen/shared/res/ic_launcher.png", write_svg(COLOURS[FIRST]), [512], lambda svg: draw(svg, 512)
    yield CLIENT / "webos/meta/icon.png", write_svg(COLOURS[FIRST]), [80], lambda svg: draw(svg, 80)
    yield CLIENT / "webos/meta/largeIcon.png", write_svg(COLOURS[FIRST]), [130], lambda svg: draw(svg, 130)
    yield CLIENT / "webos/meta/start.png", write_start(COLOURS[FIRST]), [1920], lambda svg: draw(svg, 1920)
    for name, colours in COLOURS.items():
        yield CLIENT / f"windows/runner/icons/{name}.ico", write_svg(colours), WINDOWS_SIZES, make_windows_icon


def find_leftovers(files):
    """What a colour left behind that is no longer there."""
    kinds = ["android/app/src/main/res/*/icon_*.xml", "android/app/src/main/res/*/banner_*.xml", "apple/icons/*.icon/**/*.*", "linux/icons/*", "macos/Runner/Icons/*", "windows/runner/icons/*"]
    return [file for kind in kinds for file in CLIENT.glob(kind) if file.is_file() and file not in files]


def check():
    texts, pictures = list(find_texts()), list(find_pictures())
    old = [file for file, text in texts if not file.exists() or file.read_text() != text]
    old += [
        file
        for file, svg, sizes, _ in pictures
        if not file.exists() or not all(sign(svg, size) in file.read_bytes() for size in sizes)
    ]
    return old + find_leftovers([file for file, *_ in texts + pictures])


def make():
    texts, pictures = list(find_texts()), list(find_pictures())
    for file, text in texts:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
    for file, svg, _, draw_all in pictures:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(draw_all(svg))
    for file in find_leftovers([file for file, *_ in texts + pictures]):
        file.unlink()


if __name__ == "__main__":
    if sys.argv[1:] == ["--check"]:
        old = check()
        for file in old:
            print(f"{file.relative_to(ROOT)} is out of date. tool/make_icons.py makes it anew")
        sys.exit(bool(old))
    if sys.argv[1:]:
        sys.exit(__doc__)
    make()
