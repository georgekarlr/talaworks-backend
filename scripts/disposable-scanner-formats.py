"""Generate only deterministic benign format fixtures for disposable CI."""
import io
import pathlib
import sys
import zipfile

from PIL import Image
from pypdf import PdfWriter

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "scanner"))
from structure import OFFICE, classify

MIB = 1024 * 1024


def office(main, content_type, tag):
    out = io.BytesIO()
    ns, name = tag[1:].split("}")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/' + main + '" ContentType="' + content_type + '"/></Types>')
        z.writestr("_rels/.rels", '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="' + main + '"/></Relationships>')
        z.writestr(main, '<' + name + ' xmlns="' + ns + '"/>')
    return out.getvalue()


def fixtures():
    yield "txt", "text/plain", b"Benign TalaWorks fixture\n"
    yield "csv", "text/csv", b"item,count\npaper,2\n"
    for extension, kind, mime in (("png", "PNG", "image/png"), ("jpg", "JPEG", "image/jpeg"), ("webp", "WEBP", "image/webp")):
        out = io.BytesIO()
        Image.new("RGB", (8, 8), "white").save(out, format=kind)
        yield extension, mime, out.getvalue()
    out = io.BytesIO()
    writer = PdfWriter()
    writer.add_blank_page(100, 100)
    writer.write(out)
    yield "pdf", "application/pdf", out.getvalue()
    for extension, (mime, details) in zip(("docx", "xlsx", "pptx"), OFFICE.items(), strict=True):
        yield extension, mime, office(*details)


def main():
    destination = pathlib.Path(sys.argv[1])
    destination.mkdir(mode=0o700, exist_ok=False)
    for extension, mime, data in fixtures():
        assert 0 < len(data) <= 10 * MIB
        assert classify(data, mime) == mime
        (destination / extension).write_bytes(data)
    # Benign ordinary text at the actual API upload boundary.
    data = b"ordinary text\n"
    boundary = (data * (10 * MIB // len(data) + 1))[:10 * MIB]
    assert classify(boundary, "text/plain") == "text/plain"
    (destination / "max-text").write_bytes(boundary)
    print("Nine benign format fixtures and exact 10 MiB input generated.")


if __name__ == "__main__":
    main()
