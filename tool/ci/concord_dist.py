"""Build the gitlink's Concord distribution, including its matching sidecars."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'concord'
ARCH = {'amd64': 'x86_64', 'arm64': 'aarch64'}
SYSTEM = {'linux': 'unknown-linux-gnu', 'windows': 'pc-windows-msvc', 'macos': 'apple-darwin'}
ANDROID = {
    'arm64-v8a': 'aarch64-linux-android',
    'armeabi-v7a': 'armv7-linux-androideabi',
    'x86_64': 'x86_64-linux-android',
}


def verify(folder, triple):
    manifest = json.loads((folder / 'dist.json').read_text(encoding='utf-8'))
    if manifest['schema'] != 1 or manifest['target'] != triple:
        raise ValueError('Unexpected Concord distribution target or schema')
    android = triple in ANDROID.values()
    windows = triple.endswith('windows-msvc')
    suffix = '.dll' if windows else '.dylib' if triple.endswith('darwin') else '.so'
    prefix = '' if windows else 'lib'
    names = {
        'core': 'libconcord.so' if android else 'concord.exe' if windows else 'concord',
        'tsnet': prefix + 'concord_tsnet' + suffix,
        'easytier': prefix + 'concord_easytier' + suffix,
    }
    result = {}
    for component, name in names.items():
        item = manifest[component]
        file = folder / name
        if item['file'] != name or file.is_symlink() or not file.is_file() or not file.stat().st_size:
            raise ValueError(f'Invalid Concord component: {name}')
        if not android and component != 'core' and item['pinned'] is not True:
            raise ValueError(f'Unpinned desktop library: {name}')
        digest = hashlib.sha256(file.read_bytes()).hexdigest()
        if digest != item['sha256']:
            raise ValueError(f'Digest mismatch: {name}')
        result[name] = digest
    return result


def android_env(triple, abi, work):
    ndk = Path(os.environ['ANDROID_NDK_HOME']).resolve(strict=True)
    host = ndk / 'toolchains/llvm/prebuilt/linux-x86_64'
    prefix = triple.replace('armv7-', 'armv7a-')
    cc = host / 'bin' / f'{prefix}24-clang'
    cc.resolve(strict=True)
    target = triple.replace('-', '_')
    toolchain = work / 'android.cmake'
    toolchain.write_text(f'set(ANDROID_ABI "{abi}")\nset(ANDROID_PLATFORM "android-24")\n'
                         f'include("{ndk.as_posix()}/build/cmake/android.toolchain.cmake")\n')
    return {
        'ANDROID_NDK_ROOT': str(ndk), f'CC_{target}': str(cc), f'CXX_{target}': str(cc) + '++',
        f'AR_{target}': str(host / 'bin/llvm-ar'), f'CARGO_TARGET_{target.upper()}_LINKER': str(cc),
        f'CMAKE_TOOLCHAIN_FILE_{target}': str(toolchain),
        f'BINDGEN_EXTRA_CLANG_ARGS_{target}': f'--sysroot={host}/sysroot --target={prefix}24',
        'BORING_BSSL_RUST_CPPLIB': 'c++_static',
    }


def build(platform, arch, revision):
    android = platform == 'android'
    triple = ANDROID[arch] if android else f'{ARCH[arch]}-{SYSTEM[platform]}'
    destination = ROOT / 'libclash/concord' / platform
    if android:
        destination /= arch
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temporary:
        work = Path(temporary)
        output = work / 'dist'
        env = dict(os.environ, CONCORD_PRODUCT_NAME='FlClash', GO=shutil.which('go') or 'go')
        if android:
            env.update(android_env(triple, arch, work))
        if platform == 'macos':
            env['MACOSX_DEPLOYMENT_TARGET'] = '12.0'
            env['SDKROOT'] = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
        subprocess.run(['rustup', 'target', 'add', triple], cwd=SOURCE, check=True, env=env)
        subprocess.run(['cargo', 'run', '--locked', '--target', 'host-tuple', '-p', 'xtask', '--',
                        'dist', '--target', triple, '--out', str(output), '--easytier',
                        '--remap', f'{ROOT}=.'], cwd=SOURCE, check=True, env=env)
        files = verify(output, triple)
        stage = work / 'bundle'
        stage.mkdir()
        for file in files:
            shutil.copy2(output / file, stage / file)
        if android:
            jni = ROOT / 'android/core/jni'
            env['CONCORD_LIB_DIR'] = str(output)
            env['CARGO_TARGET_DIR'] = str(ROOT / 'libclash/concord-jni-target')
            subprocess.run(['cargo', 'build', '--release', '--locked', '--target', triple],
                           cwd=jni, check=True, env=env)
            glue = Path(env['CARGO_TARGET_DIR']) / triple / 'release/libcore_jni.so'
            shutil.copy2(glue, stage / glue.name)
        else:
            (stage / 'manifest.json').write_text(json.dumps(
                {'revision': revision, 'target': triple, 'sha256': files}, sort_keys=True))
            for notice in ('LICENSE', 'THIRD_PARTY_NOTICES.md'):
                shutil.copy2(SOURCE / notice, stage / notice)
        if destination.exists():
            raise FileExistsError(f'Use a clean build directory: {destination}')
        stage.rename(destination)
        print(triple, revision, files)


def verify_staged_macos_intel(folder, revision, source):
    target = 'x86_64-apple-darwin'
    binaries = {'concord', 'libconcord_tsnet.dylib', 'libconcord_easytier.dylib'}
    notices = {'LICENSE', 'THIRD_PARTY_NOTICES.md'}
    expected = binaries | notices | {'manifest.json'}
    if folder.is_symlink() or {item.name for item in folder.iterdir()} != expected:
        raise ValueError('Unexpected staged Concord distribution')
    for name in expected:
        file = folder / name
        if file.is_symlink() or not file.is_file() or not file.stat().st_size:
            raise ValueError(f'Invalid staged Concord file: {name}')
    manifest = json.loads((folder / 'manifest.json').read_text(encoding='utf-8'))
    if manifest['revision'] != revision or manifest['target'] != target:
        raise ValueError('Staged Concord revision or target mismatch')
    if set(manifest['sha256']) != binaries:
        raise ValueError('Unexpected staged Concord binaries')
    for name in binaries:
        if hashlib.sha256((folder / name).read_bytes()).hexdigest() != manifest['sha256'][name]:
            raise ValueError(f'Staged Concord digest mismatch: {name}')
    for name in notices:
        if (folder / name).read_bytes() != (source / name).read_bytes():
            raise ValueError(f'Staged Concord notice mismatch: {name}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('platform', choices=[*SYSTEM, 'android'])
    parser.add_argument('arch', nargs='?', choices=ARCH)
    parser.add_argument('--verify-staged', action='store_true')
    args = parser.parse_args()
    if args.platform != 'android' and not args.arch:
        parser.error('desktop builds require an architecture')
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD:concord'], cwd=ROOT, text=True).strip()
    actual = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=SOURCE, text=True).strip()
    if actual != revision:
        raise ValueError('Concord is not at the pinned revision')
    if args.verify_staged:
        if (args.platform, args.arch) != ('macos', 'amd64'):
            parser.error('--verify-staged requires macos amd64')
        verify_staged_macos_intel(ROOT / 'libclash/concord/macos', revision, SOURCE)
        print('Verified staged Intel macOS Concord', revision)
        return
    for arch in ANDROID if args.platform == 'android' else [args.arch]:
        build(args.platform, arch, revision)


if __name__ == '__main__':
    main()
