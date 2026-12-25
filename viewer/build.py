"""Build viewer/viewer.html: inline the CSS, fonts, JS, sql.js and its wasm (base64) into one offline file.

Usage: python viewer/build.py   (stdlib only)
"""
import base64
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent
SRC = ROOT / "src"
OUT = ROOT / "viewer.html"


def read(rel: str) -> str:
    return (SRC / rel).resolve().read_text(encoding="utf-8")


def safe_script(js: str) -> str:
    # a literal "</script" would end the inline <script> element early
    return re.sub(r"</(script)", r"<\\/\1", js, flags=re.IGNORECASE)


def inline_fonts(css: str) -> str:
    def data_uri(m: re.Match) -> str:
        font = base64.b64encode((SRC / m.group(1)).read_bytes()).decode("ascii")
        return f'url("data:font/woff2;base64,{font}")'
    return re.sub(r'url\("([^"]+\.woff2)"\)', data_uri, css)


def main() -> None:
    html = read("index.html")
    wasm = base64.b64encode((ROOT / "vendor" / "sql-wasm.wasm").read_bytes()).decode("ascii")
    html = html.replace("/* @inline-wasm */", f'window.TMS_WASM_B64 = "{wasm}";')

    def inline(m: re.Match) -> str:
        rel = m.group(1)
        text = read(rel)
        return inline_fonts(text) if rel.endswith(".css") else safe_script(text)

    html, n = re.subn(r"/\* @inline (\S+) \*/", inline, html)
    if n != 3 or "@inline" in html:
        raise SystemExit(f"build: expected 3 inline markers, replaced {n}")
    OUT.write_text(html, encoding="utf-8", newline="\n")
    print(f"wrote {OUT} ({OUT.stat().st_size / 1024:.0f} KiB)")


if __name__ == "__main__":
    main()
