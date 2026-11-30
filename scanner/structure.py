"""Conservative structural gate. Run only inside the scanner sandbox."""
import csv
import io
import pathlib
import re
import stat
import sys
import warnings
import zipfile

MAX_BYTES = 10 * 1024 * 1024
OFFICE = {
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document":
        ("word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml", "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}document"),
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet":
        ("xl/workbook.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml", "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}workbook"),
    "application/vnd.openxmlformats-officedocument.presentationml.presentation":
        ("ppt/presentation.xml", "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml", "{http://schemas.openxmlformats.org/presentationml/2006/main}presentation"),
}
IMAGE = {"PNG": "image/png", "JPEG": "image/jpeg", "WEBP": "image/webp"}
CT = "{http://schemas.openxmlformats.org/package/2006/content-types}"
REL = "{http://schemas.openxmlformats.org/package/2006/relationships}"


def check(condition):
    if not condition:
        raise ValueError("structure rejected")


def image(data):
    from PIL import Image, ImageFile
    Image.MAX_IMAGE_PIXELS = 16_000_000
    ImageFile.LOAD_TRUNCATED_IMAGES = False
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        with Image.open(io.BytesIO(data), formats=list(IMAGE)) as img:
            kind = img.format
            check(kind in IMAGE and img.width * img.height <= Image.MAX_IMAGE_PIXELS)
            check(getattr(img, "n_frames", 1) == 1)
            img.verify()
        with Image.open(io.BytesIO(data), formats=[kind]) as img:
            img.load()
    if kind == "PNG":
        check(data.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82"))
    elif kind == "JPEG":
        check(data.endswith(b"\xff\xd9"))
    else:
        check(data[:4] == b"RIFF" and data[8:12] == b"WEBP" and int.from_bytes(data[4:8], "little") == len(data) - 8)
    return IMAGE[kind]


def text(data, expected):
    value = data.decode("utf-8-sig", errors="strict")
    check(value.strip() and not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", value))
    # Reject obviously markup-like text; never render TXT/CSV as HTML or evaluate formulas.
    check(not value.lstrip().startswith("<"))
    if expected == "text/csv":
        csv.field_size_limit(1024 * 1024)
        rows = csv.reader(io.StringIO(value, newline=""), strict=True)
        width = None
        count = 0
        for row in rows:
            count += 1
            check(count <= 100_000 and 1 <= len(row) <= 256)
            width = len(row) if width is None else width
            check(len(row) == width and all(not cell.lstrip().startswith(("=", "+", "-", "@")) for cell in row))
        check(count > 0 and width is not None and width >= 2)
    return expected


def pdf(data):
    from pypdf import PdfReader
    from pypdf.generic import DictionaryObject, ArrayObject, IndirectObject, NameObject
    check(data.startswith(b"%PDF-") and data.rstrip().endswith(b"%%EOF"))
    reader = PdfReader(io.BytesIO(data), strict=True)
    check(not reader.is_encrypted and 1 <= len(reader.pages) <= 500)
    blocked = {"/AA", "/A", "/OpenAction", "/JS", "/JavaScript", "/Launch", "/EmbeddedFiles",
               "/EF", "/RichMedia", "/XFA", "/AcroForm", "/Annots", "/URI", "/SubmitForm",
               "/GoToR", "/ImportData", "/FileAttachment", "/Movie", "/Sound", "/3D"}
    seen = set()
    stack = [reader.trailer]
    for generation, entries in reader.xref.items():
        if generation == 65535:
            continue
        for number in entries:
            if number:
                stack.append(IndirectObject(number, generation, reader))
    for number in reader.xref_objStm:
        stack.append(IndirectObject(number, 0, reader))
    count = 0
    while stack:
        item = stack.pop()
        count += 1
        check(count <= 100_000)
        if isinstance(item, IndirectObject):
            ref = (item.idnum, item.generation)
            if ref not in seen:
                seen.add(ref)
                stack.append(item.get_object())
        elif isinstance(item, DictionaryObject):
            check(not blocked.intersection(map(str, item.keys())))
            stack.extend(item.values())
        elif isinstance(item, ArrayObject):
            stack.extend(item)
        elif isinstance(item, NameObject):
            check(str(item) not in blocked)
    return "application/pdf"


def office(data):
    from defusedxml.ElementTree import fromstring
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        entries = z.infolist()
        check(1 <= len(entries) <= 500 and sum(e.file_size for e in entries) <= 40 * 1024 * 1024)
        names = set()
        roots = {}
        for e in entries:
            name = e.filename
            path = pathlib.PurePosixPath(name)
            check(name == str(path) and not path.is_absolute() and ".." not in path.parts
                  and "\\" not in name and "%" not in name and not e.is_dir()
                  and not (e.flag_bits & 1) and e.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                  and stat.S_IFMT(e.external_attr >> 16) in (0, stat.S_IFREG)
                  and name.casefold() not in names and 0 <= e.file_size <= MAX_BYTES)
            names.add(name.casefold())
            check(not re.search(r"vba|activex|embeddings|customui|externallinks|connections|oleobject|webextensions", name, re.I))
            with z.open(e) as f:
                part = f.read(MAX_BYTES + 1)
            check(len(part) == e.file_size)
            if name.endswith((".xml", ".rels")):
                root = fromstring(part, forbid_dtd=True, forbid_entities=True, forbid_external=True)
                roots[name] = root
                for node in root.iter():
                    local = node.tag.rsplit("}", 1)[-1]
                    check(local.lower() not in {"oleobject", "object", "control", "altchunk", "instrtext", "fldsimple", "dde", "f", "externalreference", "hlinkclick", "hlinkhover"})
                    if local == "Relationship":
                        check(node.tag == REL + "Relationship" and node.get("TargetMode", "Internal") == "Internal")
                        target = node.get("Target", "")
                        check(target and not re.search(r"[:\\%?#]", target))
                        check(not re.search(r"vba|activex|oleobject|external|/package$|attachedtemplate|customui|webextension", node.get("Type", ""), re.I))
                    if local in {"Override", "Default"}:
                        check(not re.search(r"macroenabled|vba|activex|oleobject|binary", node.get("ContentType", ""), re.I))
            elif name.lower().endswith((".png", ".jpg", ".jpeg", ".webp")):
                image(part)
            else:
                raise ValueError("unsupported package part")
        types = roots["[Content_Types].xml"]
        rels = roots["_rels/.rels"]
        check(types.tag == CT + "Types" and rels.tag == REL + "Relationships")
        matches = []
        for mime, (main, content_type, tag) in OFFICE.items():
            if main in roots and roots[main].tag == tag and any(
                n.tag == CT + "Override" and n.get("PartName") == "/" + main and n.get("ContentType") == content_type for n in types
            ) and any(n.tag == REL + "Relationship" and n.get("Type") == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" and n.get("Target") in (main, "/" + main) for n in rels):
                matches.append(mime)
        check(len(matches) == 1)
        return matches[0]


def classify(data, expected):
    check(1 <= len(data) <= MAX_BYTES)
    if data.startswith(b"%PDF-"):
        return pdf(data)
    if data.startswith(b"PK\x03\x04"):
        return office(data)
    if data.startswith((b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff", b"RIFF")):
        return image(data)
    if expected in ("text/plain", "text/csv"):
        return text(data, expected)
    raise ValueError("unsupported structure")


if __name__ == "__main__":
    try:
        data = pathlib.Path("/work/input").read_bytes()
        print(classify(data, sys.argv[1]))
    except Exception:
        sys.exit(1)
