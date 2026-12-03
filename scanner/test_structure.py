import hashlib
import io
import unittest
import zipfile
from structure import classify, OFFICE
from service import scan, sandbox
from unittest.mock import patch
import subprocess
import pathlib


class StructureTests(unittest.TestCase):
    def test_text_and_csv(self):
        self.assertEqual(classify(b"plain text", "text/plain"), "text/plain")
        self.assertEqual(classify(b"a,b\n1,2", "text/csv"), "text/csv")
        for data, mime in [(b"\xff\x00", "text/plain"), (b"<html>", "text/plain"), (b"a,b\n=1,2", "text/csv"), (b"a,b\n1", "text/csv")]:
            with self.assertRaises(Exception):
                classify(data, mime)

    def test_images(self):
        from PIL import Image
        for fmt, mime in [("PNG", "image/png"), ("JPEG", "image/jpeg"), ("WEBP", "image/webp")]:
            out = io.BytesIO()
            Image.new("RGB", (2, 2), "white").save(out, format=fmt)
            data = out.getvalue()
            self.assertEqual(classify(data, mime), mime)
            with self.assertRaises(Exception):
                classify(data[:10], mime)

    def test_pdf(self):
        from pypdf import PdfWriter
        writer = PdfWriter()
        writer.add_blank_page(100, 100)
        out = io.BytesIO()
        writer.write(out)
        self.assertEqual(classify(out.getvalue(), "application/pdf"), "application/pdf")
        with self.assertRaises(Exception):
            classify(b"%PDF-invalid", "application/pdf")

    def test_ooxml_package_identity_and_rejection(self):
        for mime, (main, content_type, tag) in OFFICE.items():
            namespace, local = tag[1:].split("}")
            def package(extra=False):
                buf = io.BytesIO()
                with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
                    z.writestr("[Content_Types].xml", '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/' + main + '" ContentType="' + content_type + '"/></Types>')
                    z.writestr("_rels/.rels", '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="' + main + '"/></Relationships>')
                    z.writestr(main, '<' + local + ' xmlns="' + namespace + '"/>')
                    if extra:
                        z.writestr("embeddings/unknown.bin", b"blocked")
                return buf.getvalue()
            self.assertEqual(classify(package(), mime), mime)
            with self.assertRaises(Exception):
                classify(package(True), mime)

    def test_scan_requires_both_verdicts_and_digest(self):
        data = b"fixture text"
        digest = hashlib.sha256(data).hexdigest()
        for case in ["clean", "bad_type", "scanner_error", "incomplete", "malware", "timeout"]:
            def runner(_path, _command, _timeout, malware=False):
                if not malware:
                    return 0, "text/csv" if case == "bad_type" else "text/plain"
                if case == "timeout":
                    raise TimeoutError()
                if case == "malware":
                    return 1, ""
                if case == "scanner_error":
                    return 2, ""
                if case == "incomplete":
                    return 0, "Scanned files: 0\nInfected files: 0\n"
                return 0, "/work/input: OK\nScanned files: 1\nInfected files: 0\n"
            result = scan(data, "text/plain", digest, runner)
            self.assertEqual(result["status"], "clean" if case == "clean" else "rejected" if case == "malware" else "unknown")
        self.assertEqual(scan(data, "text/plain", "a" * 64)["status"], "unknown")

    def test_sandbox_diagnostics_fail_closed(self):
        def run(_argv, **kwargs):
            kwargs["stdout"].write(b"/work/input: OK")
            kwargs["stderr"].write(b"fixture warning")
            return subprocess.CompletedProcess([], 0)
        with patch("service.subprocess.run", side_effect=run):
            with self.assertRaises(ValueError):
                sandbox(pathlib.Path("/tmp/fixture"), ["/usr/bin/clamscan"], 1, malware=True)


if __name__ == "__main__":
    unittest.main()
