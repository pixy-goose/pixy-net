"""Run from the root with Python 3.10+ and Goose v2026.6 on PATH."""
import subprocess
import tempfile
from pathlib import Path

cases = [
    ("queue elements must be flat",
     'fn main() { var b: u8[2] = [0; 2]; qput(b[..]); }'),
    ("cannot return u8&",
     'extern fn bad() -> u8&; fn main() { print(bad()); }'),
    ("non-fixed-size local",
     'coro fn bad() yield i64 { var buf: u8[>..] = []; buf.push(1); yield 0; print(buf); } fn main() { var f = bad {}; let n, ok = resume(f); print(n, ok); }'),
    ("must be a global variable",
     'fn main() { var items: i32[>..] = []; items.push(1); let i = 0 as u32 in items; print(items[i]); }'),
]

with tempfile.TemporaryDirectory() as tmp:
    src = Path(tmp) / "reject.goose"
    for message, program in cases:
        src.write_text(program, encoding="ascii")
        run = subprocess.run(["goose", "check", str(src), "--offline"],
                             capture_output=True, timeout=15)
        if run.returncode != 1 or message.encode() not in run.stderr:
            raise SystemExit(f"Expected {message!r}, got {run}")
        print("Verified rejection", message)
