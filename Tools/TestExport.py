"""Verify the standalone exporter with isolated local SQLite and EPUB fixtures."""
from pathlib import Path
from tempfile import TemporaryDirectory
import io
import json
import shutil
import sqlite3
import struct
import subprocess
import zipfile


root = Path(__file__).resolve().parents[1]
samples = root / "Verso/Samples"
build = root / "build"
build.mkdir(exist_ok=True)
with TemporaryDirectory(dir=build) as temp:
    fixture = Path(temp)
    for folder in ["BKLibrary", "AEAnnotation", "Books"]:
        (fixture / folder).mkdir()
    shutil.copyfile(samples / "Beacon.epub", fixture / "Books/11.epub")
    with zipfile.ZipFile(samples / "Orchard.epub") as src:
        src.extractall(fixture / "Books/22.epub")
    with sqlite3.connect(fixture / "BKLibrary/BKLibrary-1-sample.sqlite") as db:
        db.executescript("""
            CREATE TABLE ZBKLIBRARYASSET (ZASSETID TEXT, ZTITLE TEXT, ZPATH TEXT,
                ZISFINISHED INTEGER, ZLASTOPENDATE REAL, ZREADINGPROGRESS REAL);
            INSERT INTO ZBKLIBRARYASSET VALUES
                ('11','Северный маяк','/library/11.epub',1,710000000,0.8),
                ('22','Гранатовый сад',NULL,NULL,710020000,0.43),
                ('33','Unavailable','file:///does/not/exist.epub',NULL,NULL,NULL);
        """)
    with sqlite3.connect(fixture / "AEAnnotation/AEAnnotation-local.sqlite") as db:
        db.executescript("""
            CREATE TABLE ZAEANNOTATION (ZANNOTATIONUUID TEXT, ZANNOTATIONASSETID TEXT,
                ZANNOTATIONDELETED INTEGER, ZANNOTATIONSELECTEDTEXT TEXT,
                ZANNOTATIONNOTE TEXT, ZANNOTATIONSTYLE INTEGER);
            INSERT INTO ZAEANNOTATION VALUES
                ('a','11',0,'Человек за верстаком','Встреча',2),
                ('b','11',1,'Deleted','Do not export',1);
        """)
    tool = fixture / "fixture-export"
    subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(build / "cache"),
                    "-D", "DEBUG", "-parse-as-library", str(root / "Verso/Import/BooksPackage.swift"),
                    str(root / "Tools/ExportBooks.swift"), "-o", str(tool)], check=True)
    package = fixture / "Export.versobooks"
    subprocess.run([tool, "--fixture", fixture, package], check=True)
    with package.open("rb") as f:
        assert f.readline() == b"VERSOBOOKS/1\n"
        payload = json.loads(f.read(struct.unpack("<I", f.read(4))[0]))
        assert payload["omitted"] == 1 and not payload["missingAnnotations"]
        first, second = payload["books"]
        assert first["finished"] and first["progress"] == 0.8 and first["opened"] == 710000000
        assert first["clips"] == [{"id": "books-a", "quote": "Человек за верстаком", "note": "Встреча", "style": 2}]
        assert not second["finished"] and second["progress"] == 0.43
        assert f.read(first["bytes"]) == (samples / "Beacon.epub").read_bytes()
        with zipfile.ZipFile(io.BytesIO(f.read(second["bytes"]))) as actual, zipfile.ZipFile(samples / "Orchard.epub") as expected:
            assert actual.namelist()[0] == "mimetype" and actual.infolist()[0].compress_type == 0
            assert set(actual.namelist()) == set(expected.namelist())
            assert all(actual.read(path) == expected.read(path) for path in expected.namelist())
        assert not f.read(1)
    print("Verified both original and re-packed EPUB, dates, status, progress and annotation filtering.")
