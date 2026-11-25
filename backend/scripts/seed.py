import json
import re
import os

with open('lib/data/sources/station_data_source.dart', 'r', encoding='utf-8') as f:
    text = f.read()

stations = []
# Find all RadioStation block definitions
blocks = re.findall(r'RadioStation\((.*?)\),', text, re.DOTALL)

for b in blocks:
    def parse_field(name, default=''):
        m = re.search(r'\b' + name + r':\s*([^\n,]+)', b)
        if not m:
            return default
        raw = m.group(1).strip()
        if (raw.startswith("'") and raw.endswith("'")) or (raw.startswith('"') and raw.endswith('"')):
            return raw[1:-1]
        if raw == 'true':
            return True
        if raw == 'false':
            return False
        if raw.isdigit():
            return int(raw)
        if 'verifiedLive' in raw:
            return 'verifiedLive'
        if 'demoOnly' in raw:
            return 'demoOnly'
        if 'offline' in raw:
            return 'offline'
        return raw

    sid = parse_field('id')
    if sid:
        st = {
            'id': sid,
            'name': parse_field('name'),
            'tamilName': parse_field('tamilName'),
            'description': parse_field('description'),
            'language': parse_field('language', 'Tamil'),
            'category': parse_field('category'),
            'location': parse_field('location'),
            'logoUrl': parse_field('logoUrl'),
            'streamUrl': parse_field('streamUrl'),
            'websiteUrl': parse_field('websiteUrl'),
            'status': parse_field('status', 'verifiedLive'),
            'frequency': parse_field('frequency'),
            'bitrate': parse_field('bitrate', 128),
            'isFeatured': parse_field('isFeatured', False),
            'views': 0,
            'totalListenSeconds': 0,
            'playCount': 0
        }
        stations.append(st)

os.makedirs('backend/data', exist_ok=True)
with open('backend/data/stations.json', 'w', encoding='utf-8') as f:
    json.dump(stations, f, indent=2, ensure_ascii=False)

print(f'Successfully seeded {len(stations)} stations to backend/data/stations.json')
