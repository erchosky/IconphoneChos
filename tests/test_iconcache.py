# Iconos — Copyright © 2026. Todos los derechos reservados.
import os
import time

from iconos.iconcache import LIFETIME, IconCache


def test_saved_icons_expire_and_follow_the_app_version(tmp_path):
    cache = IconCache(tmp_path / "aparato")
    cache.write(b"png", "com.ejemplo.app", "1")
    assert cache.read("com.ejemplo.app", "1") == b"png"
    assert cache.read("com.ejemplo.app", "2") is None  # app actualizada

    old = time.time() - LIFETIME - 60
    os.utime(cache.folder / "com.ejemplo.app~1.png", (old, old))
    assert cache.read("com.ejemplo.app", "1") is None

    for bundle in ("com.apple.mobilecal", "../fuera"):
        cache.write(b"png", bundle, "1")
        assert cache.read(bundle, "1") is None

    cache.write(b"png2", "com.ejemplo.app", "2")
    assert [p.name for p in cache.folder.iterdir()] == ["com.ejemplo.app~2.png"]
