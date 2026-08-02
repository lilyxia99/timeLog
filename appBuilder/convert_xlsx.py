#!/usr/bin/env python3
"""Convert timelogData.xlsx to BackupPayload JSON format for TimeLog app."""

import zipfile
import xml.etree.ElementTree as ET
import json
import uuid
import re
from datetime import datetime

NS = {'s': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}

def col_index(ref):
    """Convert cell reference like 'A1', 'B2', 'AA3' to 0-based column index."""
    col = re.match(r'^([A-Z]+)', ref)
    if not col:
        return 0
    s = col.group(1)
    idx = 0
    for c in s:
        idx = idx * 26 + (ord(c) - ord('A') + 1)
    return idx - 1

def parse_xlsx(filepath):
    """Parse xlsx file and return sheets as lists of rows with proper column alignment."""
    with zipfile.ZipFile(filepath, 'r') as z:
        # Parse shared strings
        shared_strings = []
        if 'xl/sharedStrings.xml' in z.namelist():
            ss_xml = z.read('xl/sharedStrings.xml')
            ss_root = ET.fromstring(ss_xml)
            for si in ss_root.findall('.//s:si', NS):
                texts = si.findall('.//s:t', NS)
                shared_strings.append(''.join(t.text or '' for t in texts))

        # Get sheet names from workbook.xml
        sheet_names = []
        if 'xl/workbook.xml' in z.namelist():
            wb_xml = z.read('xl/workbook.xml')
            wb_root = ET.fromstring(wb_xml)
            for sheet_el in wb_root.findall('.//s:sheet', NS):
                sheet_names.append(sheet_el.get('name', ''))

        sheets = {}
        for name in sorted(z.namelist()):
            m = re.search(r'xl/worksheets/sheet(\d+)\.xml', name)
            if not m:
                continue
            sheet_num = int(m.group(1))
            sheet_xml = z.read(name)
            rows = parse_sheet(sheet_xml, shared_strings)
            label = sheet_names[sheet_num - 1] if sheet_num <= len(sheet_names) else f"Sheet{sheet_num}"
            sheets[sheet_num] = (label, rows)

    return sheets

def parse_sheet(xml_data, shared_strings):
    """Parse a sheet into rows, correctly handling sparse columns via cell references."""
    root = ET.fromstring(xml_data)
    rows = []
    for row_el in root.findall('.//s:sheetData/s:row', NS):
        # Find max column in this row
        cells_data = []
        for cell_el in row_el.findall('s:c', NS):
            ref = cell_el.get('r', 'A1')
            ci = col_index(ref)
            ct = cell_el.get('t', '')
            v_el = cell_el.find('s:v', NS)
            value = v_el.text if v_el is not None else ''

            if ct == 's' and value:
                idx = int(value)
                value = shared_strings[idx] if idx < len(shared_strings) else ''
            elif ct == 'inlineStr':
                t_el = cell_el.find('.//s:t', NS)
                value = t_el.text if t_el is not None else ''

            cells_data.append((ci, value or ''))

        if not cells_data:
            rows.append([])
            continue

        max_col = max(ci for ci, _ in cells_data)
        row = [''] * (max_col + 1)
        for ci, val in cells_data:
            row[ci] = val
        rows.append(row)

    return rows

def parse_datetime_str(text):
    if not text:
        return None
    for fmt in ['%Y-%m-%d %H:%M', '%Y-%m-%d %H:%M:%S']:
        try:
            dt = datetime.strptime(text.strip(), fmt)
            return dt.strftime('%Y-%m-%dT%H:%M:%SZ')
        except ValueError:
            continue
    return None

def parse_date_str(text):
    if not text:
        return None
    try:
        dt = datetime.strptime(text.strip().split()[0], '%Y-%m-%d')
        return dt.strftime('%Y-%m-%dT00:00:00Z')
    except ValueError:
        return None

def parse_schedule(text):
    if not text:
        return None, 540, 600
    date = parse_date_str(text)
    times = re.findall(r'(\d{1,2}):(\d{2})', text)
    start_min = int(times[0][0]) * 60 + int(times[0][1]) if len(times) >= 1 else 540
    end_min = int(times[1][0]) * 60 + int(times[1][1]) if len(times) >= 2 else start_min + 60
    return date, start_min, end_min

def normalize_hex(raw):
    """Convert ARGB hex like #FFEF4136 to RGB hex like #EF4136."""
    c = raw.strip().lstrip('#')
    if len(c) == 8:
        return '#' + c[2:]  # Drop alpha prefix
    if len(c) == 6:
        return '#' + c
    return '#8B8F97'

def get(row, idx, default=''):
    """Safe row access."""
    return row[idx] if idx < len(row) else default

def convert(filepath, output_path):
    sheets = parse_xlsx(filepath)

    print(f"Found {len(sheets)} sheets:")
    for num, (name, rows) in sorted(sheets.items()):
        print(f"  Sheet {num}: '{name}' — {len(rows)} rows")
        if rows:
            print(f"    Headers: {rows[0]}")

    # Identify sheets by headers
    time_rows = []
    todo_rows = []
    category_rows = []

    for num, (name, rows) in sorted(sheets.items()):
        if not rows:
            continue
        header = ' '.join(rows[0]).lower()
        if '开始时间' in header:
            time_rows = rows
            print(f"\n  → Time entries: Sheet {num} '{name}'")
        elif '分类名称' in header:
            category_rows = rows
            print(f"  → Categories: Sheet {num} '{name}'")

    # Todos: find by header with '标题' AND '状态'
    for num, (name, rows) in sorted(sheets.items()):
        if not rows:
            continue
        header = ' '.join(rows[0])
        if '标题' in header and '状态' in header:
            todo_rows = rows
            print(f"  → Todos: Sheet {num} '{name}'")
            break

    # Build categories
    categories = []
    category_by_name = {}

    for row in category_rows[1:]:
        if not row or not get(row, 0):
            continue
        cat_id = str(uuid.uuid4())
        name = get(row, 0)
        color_hex = normalize_hex(get(row, 5, '#8B8F97'))
        category_by_name[name] = cat_id
        categories.append({
            'id': cat_id,
            'name': name,
            'colorHex': color_hex,
            'sortOrder': len(categories)
        })

    print(f"\n  Categories parsed:")
    for c in categories:
        print(f"    {c['name']}: {c['colorHex']}")

    # Collect any categories from time entries not already listed
    for row in time_rows[1:]:
        cat_name = get(row, 5)
        if cat_name and cat_name not in category_by_name:
            cat_id = str(uuid.uuid4())
            category_by_name[cat_name] = cat_id
            categories.append({
                'id': cat_id,
                'name': cat_name,
                'colorHex': '#8B8F97',
                'sortOrder': len(categories)
            })

    # Build plans/todos
    plans = []
    plan_by_title = {}

    for row in todo_rows[1:]:
        if not row or not get(row, 0):
            continue
        plan_id = str(uuid.uuid4())
        title = get(row, 0)
        plan_by_title[title] = plan_id

        schedule = get(row, 4)
        date, start_min, end_min = parse_schedule(schedule)

        cat_name = get(row, 6)
        cat_id = category_by_name.get(cat_name)

        done = '完成' in get(row, 1)

        plans.append({
            'id': plan_id,
            'categoryId': cat_id,
            'date': date or datetime.now().strftime('%Y-%m-%dT00:00:00Z'),
            'startMin': start_min,
            'endMin': end_min,
            'todo': title,
            'done': done,
            'repeatType': 'none',
            'everyN': 1,
            'weekdayMask': 0,
            'monthlyDay': 1,
            'monthlyNth': 1,
            'monthlyWeekday': 1
        })

    # Build time entries
    entries = []

    for row in time_rows[1:]:
        if len(row) < 3:
            continue

        start_ts = parse_datetime_str(get(row, 2))
        if not start_ts:
            continue

        end_ts = parse_datetime_str(get(row, 3))
        cat_name = get(row, 5)
        cat_id = category_by_name.get(cat_name)
        linked_plan_title = get(row, 7)
        linked_plan_id = plan_by_title.get(linked_plan_title) if linked_plan_title else None
        notes = get(row, 8)

        entries.append({
            'id': str(uuid.uuid4()),
            'categoryId': cat_id,
            'linkedPlanId': linked_plan_id,
            'startTs': start_ts,
            'endTs': end_ts,
            'notes': notes
        })

    payload = {
        'categories': categories,
        'entries': entries,
        'plans': plans,
        'memos': []
    }

    print(f"\n✅ Conversion result:")
    print(f"   Categories: {len(categories)}")
    print(f"   Time entries: {len(entries)}")
    print(f"   Plans: {len(plans)}")

    with open(output_path, 'w', encoding='utf-8') as f:
        json.dump(payload, f, indent=2, ensure_ascii=False)

    print(f"\n📄 Saved to: {output_path}")

if __name__ == '__main__':
    xlsx_path = '/Users/lilyxia99_mac_mini/Documents/Developer/timeLog/appBuilder/timelogData.xlsx'
    json_path = '/Users/lilyxia99_mac_mini/Documents/Developer/timeLog/appBuilder/timelog-backup.json'
    convert(xlsx_path, json_path)
