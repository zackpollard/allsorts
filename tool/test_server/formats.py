"""Writes the few file formats that ffmpeg cannot."""
import itertools, struct, zipfile

PGS_CLOCK, PGS_WIDTH, PGS_HEIGHT, PGS_SHADES = 90_000, 1920, 1080, 16


def _run_length(bitmap, width):
    encoded = bytearray()
    for row in range(0, len(bitmap), width):
        for shade, run in itertools.groupby(bitmap[row:row + width]):
            length = len(list(run))
            size = bytes([length]) if length < 64 else struct.pack(">H", 0x4000 | length)
            encoded += b"\0" + (bytes([size[0] | 0x80]) + size[1:] + bytes([shade]) if shade else size)
        encoded += b"\0\0"
    return bytes(encoded)


def encode_pgs(bitmaps, width, height, start, step, shown):
    """Makes Blu-ray image subtitles. Each bitmap holds one byte per pixel and is centred near the bottom."""
    left, top = (PGS_WIDTH - width) // 2, PGS_HEIGHT - height - 60
    palette = b"".join(struct.pack(">5B", shade, 16 + shade * 219 // (PGS_SHADES - 1), 128, 128, 255 if shade else 150) for shade in range(PGS_SHADES))
    window = struct.pack(">BB4H", 1, 0, left, top, width, height)
    encoded = bytearray()

    def segment(seconds, kind, content=b""):
        encoded.extend(struct.pack(">2sIIBH", b"PG", int(seconds * PGS_CLOCK), 0, kind, len(content)) + content)

    def composition(number, state, objects=b""):
        return struct.pack(">HHBHBBBB", PGS_WIDTH, PGS_HEIGHT, 0x10, number, state, 0, 0, len(objects) // 8) + objects

    for index, bitmap in enumerate(bitmaps):
        begin, image = start + index * step, _run_length(bytes(pixel * PGS_SHADES // 256 for pixel in bitmap), width)
        segment(begin, 0x16, composition(index * 2, 0x80, struct.pack(">HBBHH", 0, 0, 0, left, top)))
        segment(begin, 0x17, window)
        segment(begin, 0x14, b"\0\0" + palette)
        segment(begin, 0x15, struct.pack(">HBB", 0, 0, 0xC0) + (len(image) + 4).to_bytes(3, "big") + struct.pack(">HH", width, height) + image)
        segment(begin, 0x80)
        segment(begin + shown, 0x16, composition(index * 2 + 1, 0))
        segment(begin + shown, 0x17, window)
        segment(begin + shown, 0x80)
    return bytes(encoded)


def turn_sideways(photo):
    """Marks a JPEG as taken with the camera held upright, so that viewers have to turn it."""
    orientation = struct.pack("<2sHIHHHIHHI", b"II", 42, 8, 1, 0x0112, 3, 1, 6, 0, 0)
    content = photo.read_bytes()
    photo.write_bytes(content[:2] + b"\xff\xe1" + struct.pack(">H", len(orientation) + 8) + b"Exif\0\0" + orientation + content[2:])


def write_epub(target, cover, title, author, plot, chapters):
    page = '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>{0}</title></head><body>{1}</body></html>'
    names = [f"chapter{number}" for number in range(1, len(chapters) + 1)]
    items = "".join(f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"/>' for name in names)
    spine = "".join(f'<itemref idref="{name}"/>' for name in names)
    links = "".join(f'<li><a href="{name}.xhtml">{heading}</a></li>' for name, (heading, _) in zip(names, chapters))
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as book:
        book.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
        book.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
                      '<rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        book.writestr("OEBPS/content.opf", '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
                      f'<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">generated:{target.stem}</dc:identifier><dc:title>{title}</dc:title>'
                      f'<dc:creator>{author}</dc:creator><dc:language>en</dc:language><dc:description>{plot}</dc:description><dc:subject>Fantasy</dc:subject><dc:date>2019-04-02</dc:date>'
                      '<meta property="dcterms:modified">2019-04-02T00:00:00Z</meta></metadata><manifest><item id="cover" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>'
                      f'<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>{items}</manifest><spine>{spine}</spine></package>')
        book.writestr("OEBPS/nav.xhtml", page.format(title, f'<nav epub:type="toc"><ol>{links}</ol></nav>'))
        book.write(cover, "OEBPS/cover.jpg")
        for name, (heading, paragraphs) in zip(names, chapters):
            book.writestr(f"OEBPS/{name}.xhtml", page.format(heading, f"<h1>{heading}</h1>" + "".join(f"<p>{text}</p>" for text in paragraphs)))


def write_pdf(target, title, pages):
    """Each page is a list of lines, the first one being its heading."""
    first = 4
    kids = " ".join(f"{first + index * 2} 0 R" for index in range(len(pages)))
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    for index, (heading, *lines) in enumerate(pages):
        text = f"BT /F1 26 Tf 60 740 Td ({heading}) Tj /F1 13 Tf 0 -40 Td 20 TL " + " ".join(f"({line}) Tj T*" for line in lines) + " ET"
        objects += [f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents {first + index * 2 + 1} 0 R >>",
                    f"<< /Length {len(text)} >>\nstream\n{text}\nendstream"]
    objects.append(f"<< /Title ({title}) >>")
    content, offsets = "%PDF-1.4\n", []
    for number, item in enumerate(objects, 1):
        offsets.append(len(content))
        content += f"{number} 0 obj\n{item}\nendobj\n"
    table = "".join(f"{offset:010} 00000 n \n" for offset in offsets)
    target.write_text(f"{content}xref\n0 {len(objects) + 1}\n0000000000 65535 f \n{table}trailer\n<< /Size {len(objects) + 1} /Root 1 0 R /Info {len(objects)} 0 R >>\nstartxref\n{len(content)}\n%%EOF\n", "latin-1")


def write_comic(target, pages, details):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_STORED) as comic:
        for number, page in enumerate(pages, 1):
            comic.write(page, f"{number:03}.jpg")
        comic.writestr("ComicInfo.xml", details)
