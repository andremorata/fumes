#!/usr/bin/env python3
"""Verifica o pacote e o bundle com dados sintéticos e diretórios temporários."""
import plistlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile

os.chdir(Path(__file__).resolve().parent.parent)
destination = Path(sys.argv[1] if len(sys.argv) > 1 else "build/novo/Fumes.app")
if destination.suffix != ".app":
    destination /= "Fumes.app"
bundle = (destination / "Contents").resolve(strict=True)
markers = [("PRIVATE_" + key).encode() for key in ("prompt", "path", "email", "token", "id", "usage_report", "result", "description")]


def run(args, env, limit=10, cwd=None):
    proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, env=env, cwd=cwd, start_new_session=True)
    try:
        out, err = proc.communicate(timeout=limit)
    except BaseException:
        # O Process do Foundation pode separar o filho em outro grupo.
        tree = subprocess.check_output(["/bin/ps", "-axo", "pid=,ppid="], timeout=3)
        parents = [tuple(map(int, row.split())) for row in tree.splitlines()]
        pids = [proc.pid]
        for parent in pids:
            pids.extend(pid for pid, ppid in parents if ppid == parent and pid not in pids)
        for pid in reversed(pids):
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        proc.wait(timeout=3)
        raise
    assert all(m not in out + err for m in markers), "Marcador privado na saída"
    if proc.returncode:
        sys.stderr.buffer.write(out + err)
        raise RuntimeError(f"Falha em {args[0]} ({proc.returncode})")
    return out, err


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    isolated = dict(PATH="/usr/bin:/bin", HOME=tmp, CFFIXED_USER_HOME=tmp)
    # O python3 do PATH pode ser diferente do interpretador das CLIs falsas.
    run(["/usr/bin/python3", "-c", "import json, os, signal, sys, time"], isolated, limit=60)
    out, err = run(["swift", "test", "-j", "4"], os.environ.copy(), limit=150)
    sys.stdout.buffer.write(out + err)

    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    assert info["CFBundleName"] == info["CFBundleExecutable"] == "Fumes"
    assert info["CFBundleIdentifier"] == "com.andremorata.fumes"
    assert info["CFBundleShortVersionString"] == plistlib.loads(Path("Support/Info.plist").read_bytes())["CFBundleShortVersionString"]
    assert not (bundle / "Helpers").exists()
    for asset in ("claude.svg", "codex.svg", "gemini.svg", "LobeIcons-LICENSE.txt"):
        assert (bundle / "Resources" / asset).read_bytes() == (Path("Sources/FumesCore/Resources") / asset).read_bytes()
    if Path("design/icone/escolhido/1024.png").exists():
        icon = bundle / "Resources" / info["CFBundleIconFile"]
        icons = root / "AppIcon.iconset"
        run(["iconutil", "-c", "iconset", icon, "-o", icons], isolated)
        for size, name in [(16, "16x16"), (32, "32x32"), (1024, "512x512@2x")]:
            png = (icons / f"icon_{name}.png").read_bytes()
            assert int.from_bytes(png[16:20], "big") == int.from_bytes(png[20:24], "big") == size
    else:
        assert "CFBundleIconFile" not in info
    app = root / "Fumes.app"
    shutil.copytree(bundle.parent, app)
    run(["codesign", "--verify", "--strict", "--deep", app], isolated)
    for language, region in [("en", "en_US"), ("pt-BR", "pt_BR"), ("pt-PT", "en_US"), ("fr", "pt_BR")]:
        work = root / language
        work.mkdir()
        out, _ = run([app / "Contents/MacOS/Fumes", "--demo", "--screenshots",
                      "-AppleLanguages", f'("{language}")', "-AppleLocale", region], isolated, limit=20, cwd=work)
        portuguese = language.startswith("pt")
        labels = "Ajustes Média diária · 1 dia Média diária · 7 dias" if portuguese else "Settings Daily average · 1 day Daily average · 7 days"
        error = "Tempo de resposta esgotado." if portuguese else "The request timed out."
        percent = "26,3%" if region == "pt_BR" else "26.3%"
        assert out.decode().strip() == f"{labels} {percent} {error}", (language, region, out)
        if language in ("en", "pt-BR"):
            screenshots = work / "build/screenshots"
            for view in ("painel", "barra", "desligadas", "ajustes"):
                for theme in ("claro", "escuro"):
                    png = (screenshots / f"{view}-{theme}.png").read_bytes()
                    assert len(png) > 1024
                    if view != "barra":
                        assert int.from_bytes(png[16:20], "big") in (404, 808)
            shutil.copytree(screenshots, Path("build/screenshots") / language, dirs_exist_ok=True)
    print("Bundle temporário OK. Quatro idiomas e 16 capturas em build/screenshots/{en,pt-BR}/.")
