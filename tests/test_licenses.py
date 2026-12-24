# Iconos — Copyright © 2026. Todos los derechos reservados.
"""El producto no puede depender de ninguna biblioteca de terceros."""

import ast
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).parent.parent


def test_no_declared_dependencies():
    project = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]
    assert project["dependencies"] == []


def test_python_imports_only_the_standard_library():
    foreign = set()
    for file in (ROOT / "iconos").glob("*.py"):
        for node in ast.walk(ast.parse(file.read_text())):
            if isinstance(node, ast.Import):
                names = [alias.name for alias in node.names]
            elif isinstance(node, ast.ImportFrom) and node.level == 0:
                names = [node.module]
            else:
                continue
            foreign |= {n.split(".")[0] for n in names} - sys.stdlib_module_names - {"iconos"}
    assert not foreign, foreign


def test_swift_has_no_packages():
    manifest = ROOT / "mac" / "Package.swift"
    if manifest.exists():
        assert ".package(" not in manifest.read_text()


def test_the_rust_version_has_no_dependencies():
    manifest = tomllib.loads((ROOT / "windows" / "Cargo.toml").read_text())
    assert not any(manifest.get(k) for k in ("dependencies", "build-dependencies", "dev-dependencies", "target"))
