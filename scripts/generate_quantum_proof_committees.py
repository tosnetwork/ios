"""Generate the seven public mobile test fixtures using the pinned host build."""
import argparse
import itertools
import shlex
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('source', type=Path)
parser.add_argument('host', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
source, host, output = [path.resolve() for path in (args.source, args.host, args.output)]
revision = subprocess.check_output(['git', '-C', source, 'rev-parse', 'HEAD'], text=True).strip()
if revision != '2a6bca85c3598d38cc93352a349bd89a21bf913e':
    parser.error('Unexpected fixture generator source revision')
subprocess.run(['cmake', '--build', host, '--target', 'test-proof-verify', '-j4'], check=True)
fixture = source / 'test/pq-native/proof-verify-test.cpp'
real = source / 'test/pq-native/data'
subprocess.run([host / 'test-proof-verify', real], check=True)
commands = subprocess.check_output(['ninja', '-t', 'commands', 'test-proof-verify'], cwd=host, text=True).splitlines()
compile_args = shlex.split(next(line for line in commands if line.endswith(' -c ' + str(fixture))))
link = shlex.split(commands[-1])
link = link[2:link.index('&&', 2)]
original_object = compile_args[compile_args.index('-o') + 1]
with tempfile.TemporaryDirectory() as temporary:
    temp = Path(temporary)
    compile_args[compile_args.index('-o') + 1] = str(temp / 'fixture.o')
    compile_args[compile_args.index('-MF') + 1] = str(temp / 'fixture.d')
    compile_args[-1] = str(temp / 'fixture.cpp')
    link[link.index(original_object)] = str(temp / 'fixture.o')
    link[link.index('-o') + 1] = str(temp / 'generator')
    for size in (1, 2, 3):
        for committee in itertools.combinations(('44', '65', '87'), size):
            # Only the successor roster changes. The real pinned verifier and
            # signing libraries are reused for every key-block rotation.
            original = 'PQAlgorithmId::mldsa44, PQAlgorithmId::mldsa65, PQAlgorithmId::mldsa87'
            body = fixture.read_text()
            if body.count(original) != 1:
                raise RuntimeError('Unexpected successor roster in fixture generator')
            (temp / 'fixture.cpp').write_text(body.replace(original, ', '.join('PQAlgorithmId::mldsa' + n for n in committee)))
            subprocess.run(compile_args, cwd=host, check=True)
            subprocess.run(link, cwd=host, check=True)
            directory = output / '-'.join(committee)
            directory.mkdir(parents=True, exist_ok=True)
            subprocess.run([temp / 'generator', '--write-mixed-fixture', directory], check=True)
