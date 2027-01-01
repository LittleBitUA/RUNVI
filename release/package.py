"""Build public RUNVI release assets from an explicit, verified file list."""
from pathlib import Path
from hashlib import sha256
from zipfile import ZipInfo, ZipFile, ZIP_DEFLATED
import json
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'dist'
VERSION = '0.35.1'
BASE = 'RUNVI_' + VERSION
CLIPS = json.loads((ROOT / 'reports/manifest.json').read_text('utf-8'))['files']
PAYLOAD = ['scripts/runvi_30.luau', 'scripts/runvi/logo.png', 'scripts/runvi/flow-bold-italic.ttf',
           'scripts/runvi/font-license.txt'] + [f'scripts/runvi/scene{j}.png' for j in (1,2,3,5,6)]
PAYLOAD += ['mods/stream/addon/' + row['file'] for row in CLIPS]


def require(ok, msg):
    if not ok:
        raise SystemExit(msg)


def digest(data):
    return sha256(data).hexdigest()


def blob(name):
    path = ROOT / name
    require(path.resolve().is_relative_to(ROOT) and not path.is_symlink(), f'Unsafe path {name}')
    return path.read_bytes()


def validate():
    require(f"local VERSION='{VERSION}'" in blob(PAYLOAD[0]).decode('utf-8'), 'Runtime version mismatch')
    require(len(PAYLOAD) == len(set(PAYLOAD)) == 117, 'Unexpected payload count')
    actual = {p.relative_to(ROOT).as_posix() for d in ('scripts', 'mods') for p in (ROOT/d).rglob('*') if p.is_file()}
    require(actual == set(PAYLOAD), 'File list mismatch: '+repr(actual ^ set(PAYLOAD)))
    require(sum(r['frames'] for r in CLIPS) == 8054, 'Frame count mismatch')
    for row in CLIPS:
        name = row['file']
        require(name == "rv78_{model}_{clip}.zcd".format(**row), name)
        require(row['tracks'] == 78 and row['translation_tracks'] == 1, name)
        require(digest(blob('mods/stream/addon/' + name)) == row['sha256'], f'Clip hash mismatch {name}')
    rigs = {r['model'] for r in CLIPS}
    require(len(rigs) == 2 and len({r['clip'] for r in CLIPS}) == 54, 'Expected 54 clips per rig')
    hashes = ''.join(f'{digest(blob(p))}  ./{p}\n' for p in sorted(PAYLOAD))
    ledger = ROOT / 'SHA256SUMS.txt'
    if sys.argv[1:] == ['--refresh-manifest']:
        ledger.write_bytes(hashes.encode('ascii'))
    require(ledger.read_bytes() == hashes.encode('ascii'), 'Review payload changes before refreshing SHA256SUMS.txt')


def archive(suffix, names):
    name = BASE+'_'+suffix+'.zip'
    dest = OUT / name
    with ZipFile(dest, 'w') as z:
        for path in sorted(names):
            info = ZipInfo(path, date_time=(2027,1,1,0,0,0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            z.writestr(info, blob(path), compress_type=ZIP_DEFLATED, compresslevel=8)
    with ZipFile(dest) as z:
        require(z.testzip() is None and sorted(z.namelist()) == sorted(names), 'Invalid '+name)
        for path in z.namelist():
            require(z.read(path) == blob(path), 'Corrupt '+path)
    print(name, len(names), 'entries')
    return f'{digest(dest.read_bytes())}  {name}\n'


if __name__ == '__main__':
    validate()
    OUT.mkdir(exist_ok=True)
    common = ['THIRD_PARTY.md', 'VISE-LICENSE.txt', 'NOTICE.md']
    runtime = PAYLOAD + common + ['SHA256SUMS.txt', 'Install-RUNVI.ps1', 'Collect-RUNVI-Log.ps1',
                                'README.md', 'README.en.md', 'docs/Guide.uk.txt', 'docs/images/modes.png',
                                'docs/images/controls.png', 'reports/QA_0351.md', 'reports/Motion.uk.txt']
    offline = common + ['scripts/runvi/font-license.txt', 'previews/RUNVI_0.35.1_menu.html',
                        'previews/RUNVI_0.35.0_preview.html','previews/README.md']
    sums = archive('Windows', runtime) + archive('Previews', offline)
    (OUT / (BASE + '_SHA256SUMS.txt')).write_bytes(sums.encode('ascii'))
    print(sums, end='')
