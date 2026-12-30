"""Number plates for the traffic: 8 rows, front | rear, 256x80 px each. usage: python3 tools/build_plates.py (Pillow)"""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT = '/System/Library/Fonts/Supplemental/DIN Condensed Bold.ttf'
PLATES = ['LEB 4091', 'LHR 7316', 'LEA 2258', 'LEC 9043', 'LZA 1187', 'LEF 6620', 'LXR 3574', 'LRK 8402']
sheet = Image.new('RGB', (512, 80 * len(PLATES)))
for row, text in enumerate(PLATES):
    for col in range(2):
        im = Image.new('RGB', (512, 160), (228, 226, 214))
        d = ImageDraw.Draw(im)
        d.rounded_rectangle((8, 8, 503, 151), 14, outline=(28, 27, 24), width=7)
        d.text((256, 82), text, font=ImageFont.truetype(FONT, 128), fill=(24, 23, 21), anchor='mm')
        d.text((256, 141), 'PUNJAB', font=ImageFont.truetype(FONT, 22), fill=(30, 90, 45), anchor='mm')
        sheet.paste(im.resize((256, 80), Image.LANCZOS), (col * 256, row * 80))
sheet.save(os.path.join(ROOT, 'godot', 'assets', 'textures', 'traffic', 'plates.png'))
print('plates', len(PLATES))
