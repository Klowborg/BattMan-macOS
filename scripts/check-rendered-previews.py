#!/usr/bin/env python3
"""Check continuous motion, data response, closed-panel/toggle gates and reduced motion."""
import hashlib
import sys
from pathlib import Path
folder = Path(sys.argv[1] if len(sys.argv) > 1 else 'Review/motion-fix')
def digest(name):
    return hashlib.sha256((folder / name).read_bytes()).digest()
for style in ['Sources', 'Streams', 'Balance', 'Meters', 'Trend']:
    changes = digest(f'motion-{style}-a.png') != digest(f'motion-{style}-b.png')
    assert changes, f'{style}: no continuous motion with active readings'
    assert digest(f'reduced-{style}-a.png') == digest(f'reduced-{style}-b.png'), f'{style}: Reduce Motion failed'
    assert digest(f'changed-{style}.png') != digest(f'reduced-{style}-a.png'), f'{style}: did not respond to new readings'
    for state in ['hidden', 'off']:
        assert digest(f'{state}-{style}-a.png') == digest(f'{state}-{style}-b.png'), f'{style}: animation continued while {state}'
    print(f'PASS: {style}: continuous motion, reduced motion, closed panel, toggle and changed readings')
assert len({digest(f'reduced-{style}-a.png') for style in ['Sources', 'Streams', 'Balance', 'Meters', 'Trend']}) == 5
print('PASS: all five visualizations render differently')
