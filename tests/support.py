"""Make the sign-in worker's modules in signin/ importable by unittest discovery."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
SIGNIN = ROOT / "signin"
sys.path.insert(0, str(SIGNIN))


def string_literals(source, call=None, key=None):
    """The string constants a module passes as the first argument of `call(...)`, or as the value of `key`
    in a dict literal, including both branches of a conditional. Checks that a code set names every code."""
    import ast
    found = set()

    def strings(node):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return {node.value}
        if isinstance(node, ast.IfExp):
            return strings(node.body) | strings(node.orelse)
        return set()

    for node in ast.walk(ast.parse((SIGNIN / source).read_text())):
        if call and isinstance(node, ast.Call) and getattr(node.func, "id", None) == call and node.args:
            found |= strings(node.args[0])
        if key and isinstance(node, ast.Dict):
            for name, value in zip(node.keys, node.values):
                if isinstance(name, ast.Constant) and name.value == key:
                    found |= strings(value)
    return found
