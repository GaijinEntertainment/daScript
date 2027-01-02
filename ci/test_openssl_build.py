#!/usr/bin/env python3
"""Tests for the OpenSSL that cmake/DasOpenSSL.cmake builds from source with
cmake/openssl_build.cmake, run through `cmake`.

Run: python3 ci/test_openssl_build.py
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest


CMAKE = Path(__file__).resolve().parents[1] / 'cmake'


class OpenSSLTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        self.source = self.root / 'source'
        self.source.mkdir()
        self.compiler = self.root / 'cl.exe'
        self.compiler.write_bytes(b'compiler')
        self.cache = self.root / 'cache'
        (self.source / 'CMakeLists.txt').write_text('''
cmake_minimum_required(VERSION 3.24)
project(OpenSSLFixture NONE)
set(WIN32 TRUE)
set(MSVC TRUE)
if(NOT DEFINED PROBE_SIZE)
    set(PROBE_SIZE 8)
endif()
set(CMAKE_SIZEOF_VOID_P ${PROBE_SIZE})
set(CMAKE_C_COMPILER "''' + self.compiler.as_posix() + '''")
set(CMAKE_C_COMPILER_VERSION 19.44)
set(CMAKE_CXX_COMPILER_ID MSVC)
include("''' + CMAKE.as_posix() + '''/DasOpenSSL.cmake")
file(WRITE "${CMAKE_BINARY_DIR}/root" "${OPENSSL_ROOT_DIR}")
''', encoding='ascii')

    def configure(self, name, options=(), **environment):
        build = self.root / name
        env = dict(os.environ, DASLANG_OPENSSL_DIR=str(self.cache))
        env.update(environment)
        result = subprocess.run(['cmake', '-S', str(self.source),
            '-B', str(build), '-DCMAKE_DISABLE_FIND_PACKAGE_OpenSSL=TRUE',
            *options], capture_output=True, text=True, env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return build, Path((build / 'root').read_text())

    def populate(self, root):
        files = ('include/openssl/ssl.h', 'include/openssl/opensslv.h',
                 'lib/libcrypto.lib', 'lib/libssl.lib')
        for name in files:
            file = root / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(name.encode('ascii'))
        script = self.root / 'stamp.cmake'
        script.write_text('include("' + CMAKE.as_posix() +
            '/openssl_build.cmake")\n' +
            'das_openssl_fingerprint("' + root.as_posix() +
            '" fingerprint)\nfile(WRITE "' + root.as_posix() +
            '/complete" "${fingerprint}")\n', encoding='ascii')
        subprocess.run(['cmake', '-P', str(script)], check=True)

    def script(self, text, **environment):
        script = self.root / 'probe.cmake'
        script.write_text('include("' + CMAKE.as_posix() +
                          '/openssl_build.cmake")\n' + text, encoding='ascii')
        return subprocess.run(['cmake', '-P', str(script)],
            capture_output=True, text=True, env=dict(os.environ, **environment))

    def test_identical_dependency_is_reused_across_build_directories(self):
        _, root = self.configure('cold')
        self.populate(root)
        build, reused = self.configure('warm',
                                      CMAKE_BUILD_PARALLEL_LEVEL='3')
        self.assertEqual(root, reused)
        for _ in range(2):
            result = subprocess.run(['cmake', '--build', str(build),
                '--target', 'openssl_build', '--config', 'Release'],
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0,
                             result.stdout + result.stderr)
            self.assertIn('OpenSSL: reusing', result.stdout)

    def test_reuse_does_not_rebuild_dependent_external_project(self):
        with (self.source / 'CMakeLists.txt').open('a') as source:
            source.write('''
include(ExternalProject)
ExternalProject_Add(consumer
    DEPENDS openssl_build
    DOWNLOAD_COMMAND ""
    CONFIGURE_COMMAND "${CMAKE_COMMAND}" -E touch
        "${CMAKE_BINARY_DIR}/configured"
    BUILD_COMMAND "${CMAKE_COMMAND}" -E touch
        "${CMAKE_BINARY_DIR}/built"
    INSTALL_COMMAND "${CMAKE_COMMAND}" -E touch
        "${CMAKE_BINARY_DIR}/installed")
''')
        build, root = self.configure('consumer', options=['-G', 'Ninja'])
        self.populate(root)
        command = ['cmake', '--build', str(build), '--target', 'consumer']
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        outputs = [build / name for name in
                   ('configured', 'built', 'installed')]
        times = [path.stat().st_mtime_ns for path in outputs]
        explain = subprocess.run(command + ['--', '-n', '-d', 'explain'],
                                 capture_output=True, text=True)
        self.assertEqual(explain.returncode, 0,
                         explain.stdout + explain.stderr)
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('OpenSSL: reusing', result.stdout)
        self.assertEqual(times, [path.stat().st_mtime_ns for path in outputs],
                         explain.stdout + explain.stderr + result.stdout)

    def test_toolchain_changes_invalidate_the_dependency(self):
        _, original = self.configure('original', WindowsSDKVersion='one')
        self.populate(original)
        _, sdk = self.configure('sdk', WindowsSDKVersion='two')
        self.assertNotEqual(original, sdk)
        self.compiler.write_bytes(b'new compiler')
        _, compiler = self.configure('compiler', WindowsSDKVersion='one')
        self.assertNotEqual(original, compiler)

    def test_architecture_flags_and_build_tools_change_identity(self):
        _, original = self.configure('original')
        _, flags = self.configure('flags', CFLAGS='-DTEST=1')
        self.assertNotEqual(original, flags)
        _, x86 = self.configure('x86', options=['-DPROBE_SIZE=4'])
        self.assertNotEqual(original, x86)
        tools = self.root / 'tools'
        tools.mkdir()
        tool = tools / 'nasm.exe'
        tool.write_bytes(b'assembler one')
        tool.chmod(0o755)
        env = dict(PATH=str(tools) + os.pathsep + os.environ['PATH'])
        _, first = self.configure('tool-one', **env)
        tool.write_bytes(b'assembler two')
        _, second = self.configure('tool-two', **env)
        self.assertNotEqual(first, second)

    def test_explicit_cache_and_build_local_default_are_preserved(self):
        shared = self.root / 'shared'
        _, root = self.configure('explicit',
                                options=['-DOPENSSL_ROOT_DIR=' + str(shared)])
        self.assertTrue(root.is_relative_to(shared))
        build, root = self.configure('default', DASLANG_OPENSSL_DIR='')
        self.assertTrue(root.is_relative_to(build / 'openssl'))

    def test_toolchain_prebuilt_is_discovered_without_a_root_hint(self):
        modules = self.root / 'modules'
        modules.mkdir()
        (modules / 'FindOpenSSL.cmake').write_text('''
set(OpenSSL_FOUND TRUE)
set(OPENSSL_VERSION 3.5.1)
set(OPENSSL_ROOT_DIR "''' + self.cache.as_posix() + '''")
add_library(OpenSSL::Crypto INTERFACE IMPORTED)
add_library(OpenSSL::SSL INTERFACE IMPORTED)
''', encoding='ascii')
        _, root = self.configure('prebuilt', options=[
            '-DCMAKE_DISABLE_FIND_PACKAGE_OpenSSL=FALSE',
            '-DCMAKE_MODULE_PATH=' + str(modules)])
        self.assertEqual(root, self.cache)

    def test_partial_or_corrupt_install_is_rebuilt(self):
        _, root = self.configure('cold')
        self.populate(root)
        (root / 'lib/libssl.lib').write_bytes(b'corrupt')
        result = self.script('das_openssl_complete("' + root.as_posix() +
            '" complete)\nif(complete)\nmessage(FATAL_ERROR "corrupt")\n'
            'endif()\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        (root / 'lib/libssl.lib').unlink()
        result = self.script('das_openssl_complete("' + root.as_posix() +
            '" complete)\nif(complete)\nmessage(FATAL_ERROR "partial")\n'
            'endif()\n')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_downloads_require_the_pinned_content(self):
        source = self.root / 'source.bin'
        source.write_bytes(b'dependency archive')
        digest = hashlib.sha256(source.read_bytes()).hexdigest()
        destination = self.root / 'download.bin'
        command = ('das_openssl_download("' + source.as_uri() +
            '" "SHA256=' + digest + '" "' + destination.as_posix() + '")\n')
        result = self.script(command)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(destination.read_bytes(), source.read_bytes())
        result = self.script(command.replace(digest, '0' * 64))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('HASH mismatch', result.stderr)
        source.unlink()
        destination.unlink()
        result = self.script(command)
        self.assertNotEqual(result.returncode, 0)

    def test_reuse_waits_for_the_cache_writer(self):
        _, root = self.configure('cold')
        self.populate(root)
        ready, finished = self.root / 'ready', self.root / 'finished'
        locker = self.root / 'locker.cmake'
        locker.write_text('file(LOCK "' + self.cache.as_posix() +
            '/build.lock" GUARD PROCESS TIMEOUT 10)\nfile(WRITE "' +
            ready.as_posix() + '" "ready")\nexecute_process(COMMAND "' +
            Path(shutil.which('cmake')).as_posix() +
            '" -E sleep 1.5)\nfile(WRITE "' + finished.as_posix() +
            '" "finished")\n', encoding='ascii')
        writer = subprocess.Popen(['cmake', '-P', str(locker)])
        try:
            deadline = time.monotonic() + 10
            while not ready.exists():
                self.assertIsNone(writer.poll())
                self.assertLess(time.monotonic(), deadline)
                time.sleep(0.01)
            result = self.script('set(OPENSSL_ROOT_DIR "' + root.as_posix() +
                '")\ndas_openssl_build()\n')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(finished.exists())
            self.assertIn('OpenSSL: reusing', result.stdout)
        finally:
            writer.wait(timeout=10)

    def test_workers_are_read_at_build_time_and_invalid_values_fail(self):
        cores = self.script('cmake_host_system_information(RESULT cores '
            'QUERY NUMBER_OF_LOGICAL_CORES)\nmessage(STATUS "cores=${cores}")\n')
        cores = cores.stdout.split('cores=')[1].split()[0]
        for value, expected in (('', cores), ('7', '7'), ('0', None),
                                ('-1', None), ('fast', None)):
            with self.subTest(workers=value):
                result = self.script('das_openssl_workers(workers)\n'
                    'message(STATUS "workers=${workers}")\n',
                    CMAKE_BUILD_PARALLEL_LEVEL=value)
                if expected:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn('workers=' + expected, result.stdout)
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn('Invalid CMAKE_BUILD_PARALLEL_LEVEL',
                                  result.stderr)

    @unittest.skipIf(os.name == 'nt', 'POSIX fake executables')
    def test_worker_invokes_bounded_jom_and_scrubs_clang_includes(self):
        tools = self.root / 'tools'
        tools.mkdir()
        log = self.root / 'calls.jsonl'
        fake = '''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
with open(os.environ['PROBE_LOG'], 'a') as target:
    target.write(json.dumps([Path(sys.argv[0]).name, sys.argv[1:],
                            os.environ.get('INCLUDE')]) + '\\n')
sys.exit(9 if os.environ.get('PROBE_FAIL') in
         [Path(sys.argv[0]).name, *sys.argv[1:]] else 0)
'''
        for name in ('perl', 'jom'):
            executable = tools / name
            executable.write_text(fake, encoding='ascii')
            executable.chmod(0o755)
        install = self.root / 'install'
        self.populate(install)
        (install / 'complete').unlink()
        command = ('set(OPENSSL_ROOT_DIR "' + install.as_posix() + '")\n'
            'set(OPENSSL_ARCH VC-WIN64A)\n'
            'set(OPENSSL_COMPILER "' + self.compiler.as_posix() + '")\n'
            'das_openssl_workers(workers)\n'
            'das_openssl_compile("' + self.source.as_posix() + '" "' +
            (tools / 'jom').as_posix() + '" "${workers}")\n')
        environment = dict(PATH=str(tools) + os.pathsep + os.environ['PATH'],
            INCLUDE='/msvc/include;/llvm/lib/clang/19/include;/sdk/include',
            CMAKE_BUILD_PARALLEL_LEVEL='7', PROBE_LOG=str(log))
        result = self.script(command, **environment)
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in log.read_text().splitlines()]
        self.assertEqual([call[0] for call in calls], ['perl', 'jom', 'jom'])
        self.assertIn('no-makedepend', calls[0][1])
        self.assertIn('no-tests', calls[0][1])
        self.assertIn('CC=' + self.compiler.as_posix(), calls[0][1])
        self.assertIn('-FS', calls[0][1])
        self.assertEqual(calls[1][1], ['-j', '7', 'build_sw'])
        self.assertEqual(calls[2][1], ['-j', '7', 'install_sw'])
        self.assertTrue(all(call[2] == '/msvc/include;/sdk/include'
                            for call in calls))
        self.assertTrue((install / 'complete').exists())
        for failure in ('perl', 'build_sw', 'install_sw'):
            (install / 'complete').unlink(missing_ok=True)
            result = self.script(command, **environment, PROBE_FAIL=failure)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((install / 'complete').exists())
        (install / 'lib/libssl.lib').unlink()
        result = self.script(command, **environment)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('OpenSSL installation is incomplete', result.stderr)
        self.assertFalse((install / 'complete').exists())


if __name__ == '__main__':
    unittest.main()
