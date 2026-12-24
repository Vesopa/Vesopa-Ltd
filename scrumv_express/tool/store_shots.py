"""Pick 8 store screenshots per device (the most both stores show) from the
frames test/zz_store_shots_test.dart wrote, as RGB JPEG (no transparency,
which App Store Connect refuses).  python3 tool/store_shots.py SHOT_DIR"""
import os
import sys

from PIL import Image

PICK = ['02-home', '04-menu', '05-dish', '06-basket', '08-tracking', '09-group', '10-rewards', '11-orders']
src = sys.argv[1] if len(sys.argv) > 1 else 'build/store-shots'
for device in ['iphone-6.7', 'ipad-13', 'play-phone']:
    out = f'store/screenshots/{device}'
    os.makedirs(out, exist_ok=True)
    for i, name in enumerate(PICK, 1):
        Image.open(f'{src}/{device}/{name}.png').convert('RGB').save(f'{out}/{i:02d}-{name[3:]}.jpg', quality=88, optimize=True)
