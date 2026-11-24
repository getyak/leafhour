"""Reproduce the numbered Vietnamese Wikisource reading text of Truyện Kiều."""
import re
from html import unescape

REVISION = 206607
LINE_COUNT = 3254
VERSE_BLOCK = re.compile(r'<div class="poem">\s*<p>(.*?)</p>\s*</div>', re.S)
LINE_NUMBER = re.compile(
    r'<span[^>]*><span class="OptionText"[^>]*><span id="dong(\d+)"[^>]*></span>'
    r'<span[^>]*>(\d+)</span></span></span>'
)
LINE_BREAK = re.compile(r'<br\s*/?>')
NOTICES = (
    'Truyện Kiều (Đoạn Trường Tân Thanh), by Nguyễn Du (1765–1820). '
    'The underlying work is public domain. Quốc ngữ transcription from Vietnamese '
    'Wikisource contributors, revision 206607: https://vi.wikisource.org/w/index.php?oldid=206607. '
    'Contributor history: https://vi.wikisource.org/w/index.php?curid=7350&action=history. '
    'Wikisource contributions are available under CC BY-SA 4.0 '
    '(https://creativecommons.org/licenses/by-sa/4.0/). '
    'Leafhour removed the website’s verse numbers and grouped the lines for reading.'
)


def source_scope(source_id, raw, part):
    if source_id != REVISION or part is not None:
        raise ValueError('Unsupported Truyện Kiều source edition')
    verse, = VERSE_BLOCK.findall(raw.decode('utf-8'))
    return LINE_NUMBER.sub('', verse)


def extract(source_id, raw, part):
    scope = source_scope(source_id, raw, part)
    lines = [unescape(line).strip() for line in LINE_BREAK.split(scope)]
    if len(lines) != LINE_COUNT or any(not line or '<' in line or '>' in line for line in lines):
        raise ValueError('Unexpected verse markup or line count in Truyện Kiều')
    numbered_lines = LINE_BREAK.split(VERSE_BLOCK.search(raw.decode('utf-8'))[1])
    for line_number, line in enumerate(numbered_lines, start=1):
        expected = [(str(line_number), str(line_number))] if line_number % 5 == 0 else []
        if LINE_NUMBER.findall(line) != expected:
            raise ValueError(f'Unexpected Wikisource verse number at line {line_number}')

    chapters = []
    boundaries = [*range(0, 3200, 400), LINE_COUNT]
    for start, end in zip(boundaries, boundaries[1:]):
        chapters.append({
            'title': f'Câu {start + 1}–{end}',
            'kind': 'body',
            'titleAttribution': 'editorial_navigation',
            'paragraphs': ['\n'.join(lines[i:min(i + 4, end)]) for i in range(start, end, 4)],
        })
    return {'chapters': chapters, 'notices': NOTICES}
