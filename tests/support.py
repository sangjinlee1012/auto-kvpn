"""Shared test setup: import the modules beside tests/ and the extensionless `kvpn` command."""
import importlib.machinery
import importlib.util
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


def load_command():
    loader = importlib.machinery.SourceFileLoader("kvpn_command", str(ROOT / "kvpn"))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module
