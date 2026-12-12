"""기존 번역과 검증된 보완 XML을 묶는 주타이쿤 2 한국어 패치 빌더.

Python 3.9 이상과 표준 라이브러리만 사용합니다. 게임이나 네트워크에는
접근하지 않습니다. manifest.json은 보완판 source 파일의 기준이며 기존판은 사용하지 않습니다.
"""

import argparse
from datetime import date
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sys
import xml.etree.ElementTree as ET
import zipfile


PACKAGE = Path(__file__).resolve().parent
REPOSITORY = PACKAGE.parent
RELEASE_DATE = "2026-10-11"
OUTPUT_NAME = "ZZZZZZKorlang" + RELEASE_DATE + "-Complete-Gulim.z2f"
PRETENDARD_OUTPUT_NAME = "ZZZZZZKorlang" + RELEASE_DATE + "-Complete-Pretendard.z2f"
FONT_FAMILIES = {"system": "Gulim", "pretendard": "Pretendard"}
ADDON_EDITIONS = {
    "bugfix-modernpc": ("bugfix_modernpc", "-Addon-Bugfix-ModernPC"),
    "rr-zoopedia": ("rr_zoopedia", "-Addon-RR-Zoopedia"),
    "bp-zoopedia": ("bp_zoopedia", "-Addon-BluePlanet-Zoopedia"),
}
LANGUAGE_UI_SUFFIXES = (
    "/ui.xml",
    "_ui.xml",
    "/ui2.xml",
    "/ui_rr.xml",
    "/zzz_ui_patched_rr.xml",
)
PRETENDARD_UI_SUFFIXES = LANGUAGE_UI_SUFFIXES + (
    "/mapselect.xml",
    "/zoopedia.xml",
    "/ztphotomode.xml",
    "/error_messages.xml",
    "/tools.xml",
)
PRETENDARD_REGULAR_LOCIDS = frozenset({
    "messages:normal_format",
    "messages:good_format",
    "messages:bad_format",
    "guestthoughtformat:thought_format",
    "entityinfo:thought_format",
    "entityinfo:text_format",
    "entityinfo:species_label",
    "entityinfo:filter_show_format",
    "diseasemode:format",
    "mainmenu:legalcopy1",
    "mainmenu:motdtext",
    "customer:welcome_text",
    "customer:yes_text",
    "customer:no_text",
    "loadgame:prompt",
    "savegame:prompt",
    "photochal:intro_text_format",
    "photochal:choice_text_format",
    "scenario:intro_text_format",
    "scenario:instant_format",
    "zoostatus:award_text_format",
    "zoostatus:months_label_format",
    "zoostatus:misc_label_format",
    "zoostatus:misc_label_green_format",
    "zoostatus:misc_label_red_format",
})
EXPECTED_FILES = 431
EXPECTED_LANGUAGE_FILES = 332
EXPECTED_UI_FILES = 97
EXPECTED_CONFIG_FILES = 2
EXPECTED_BASE_FILES = 364
EXPECTED_ARCHIVE_FILES = 485
FIXED_TIMESTAMP = (2026, 10, 10, 0, 0, 0)
TOKEN_PATTERN = re.compile(
    r"%[A-Za-z_][A-Za-z0-9_]*%|%(?:\d+\$)?[-+#0]*\d*(?:\.\d+)?[sdifugx]|\{\d+\}"
)
REFERENCE_ATTRIBUTES = frozenset({
    "src", "href", "image", "bgimg", "locid", "short", "long", "help",
    "msg", "data", "file", "modelfile", "template", "templateName", "ids",
    "opener", "sound", "cursor", "format", "fmt", "posformat",
})


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def signature(value):
    encoded = json.dumps(value, ensure_ascii=False, sort_keys=True,
                         separators=(",", ":")).encode("utf-8")
    return sha256(encoded)


def xml_facts(data):
    """태그, ID, 실행 형식 토큰, 리소스 참조의 정적 검증값을 계산합니다."""
    root = ET.fromstring(data)
    nodes = list(root.iter())
    ids = []
    references = []
    formats = []
    structure = []
    loc_count = 0
    for index, node in enumerate(nodes):
        structure.append([index, node.tag, sorted(node.attrib.items()), len(node)])
        if node.tag == "LOC_STRING":
            loc_count += 1
            if not node.get("_locID"):
                raise ValueError("_locID가 없는 LOC_STRING입니다.")
        for key, value in sorted(node.attrib.items()):
            if key in ("_locID", "locid", "id", "ids", "version"):
                ids.append([index, key, value])
            if key in REFERENCE_ATTRIBUTES:
                references.append([index, key, value])
        values = [("text", node.text), ("tail", node.tail)]
        values.extend(("attribute:" + key, value)
                      for key, value in sorted(node.attrib.items()))
        for field, value in values:
            found = TOKEN_PATTERN.findall(value or "")
            if found:
                formats.append([index, field, found])
    return {
        "bytes": len(data),
        "sha256": sha256(data),
        "node_count": len(nodes),
        "loc_string_count": loc_count,
        "id_signature_sha256": signature(ids),
        "format_token_signature_sha256": signature(formats),
        "reference_signature_sha256": signature(references),
        "structure_attribute_signature_sha256": signature(structure),
    }


def validate_path(name):
    if not isinstance(name, str) or "\\" in name or ":" in name:
        raise ValueError("허용되지 않은 XML 경로입니다.")
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts or str(path) != name:
        raise ValueError("허용되지 않은 XML 경로입니다: " + name)
    if path.suffix != ".xml":
        raise ValueError("XML 파일만 허용합니다: " + name)
    if not (name.startswith("lang/1033/") or path.parts[0].lower() == "ui"
            or name in ("config/imeui.xml", "config/locale.xml")):
        raise ValueError("언어/UI 폴더와 지정된 IME 글꼴 XML만 허용합니다: " + name)
    return path


def validate_addon_path(name, edition):
    if edition in ("rr-zoopedia", "bp-zoopedia"):
        return validate_path(name)
    if edition != "bugfix-modernpc":
        raise ValueError("지원하지 않는 애드온 배포판입니다: " + str(edition))
    if not isinstance(name, str) or "\\" in name or ":" in name:
        raise ValueError("허용되지 않은 XML 경로입니다.")
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts or str(path) != name or not path.parts:
        raise ValueError("허용되지 않은 XML 경로입니다: " + name)
    if path.suffix != ".xml":
        raise ValueError("XML 파일만 허용합니다: " + name)
    lower = name.lower()
    if (lower in ("config/locale.xml", "config/imeui.xml")
            or lower.startswith("lang/")
            or lower.startswith("ui/zoopedia/")):
        raise ValueError("한글판 및 글꼴·주피디아 설정 경로는 애드온에서 덮어쓸 수 없습니다: " + name)
    if path.parts[0].lower() not in ("config", "ui", "world", "entities"):
        raise ValueError("bugfix-modernpc 애드온에서 허용되지 않은 상위 경로입니다: " + name)
    return path


def _is_link(entry):
    return entry.is_symlink() or getattr(entry, "is_junction", lambda: False)()


def validate_sources():
    manifest = json.loads((PACKAGE / "manifest.json").read_text(encoding="utf-8"))
    if manifest.get("schema_version") != 1 or manifest.get("output_name") != OUTPUT_NAME:
        raise ValueError("지원하지 않는 매니페스트입니다.")
    records = manifest.get("files", [])
    if len(records) != EXPECTED_FILES:
        raise ValueError("검증 대상은 정확히 431개 XML이어야 합니다.")
    names = [record["path"] for record in records]
    source_names = [record.get("source_path", record["path"]) for record in records]
    if len(set(names)) != len(names) or len(set(name.casefold() for name in names)) != len(names):
        raise ValueError("매니페스트에 중복 경로가 있습니다.")
    if (len(set(source_names)) != len(source_names)
            or len(set(name.casefold() for name in source_names)) != len(source_names)):
        raise ValueError("매니페스트에 중복 소스 경로가 있습니다.")
    for name in names + source_names:
        validate_path(name)
    language_count = sum(name.startswith("lang/1033/") for name in names)
    ui_count = sum(PurePosixPath(name).parts[0].lower() == "ui" for name in names)
    config_count = sum(name.startswith("config/") for name in names)
    if (language_count != EXPECTED_LANGUAGE_FILES or ui_count != EXPECTED_UI_FILES
            or config_count != EXPECTED_CONFIG_FILES):
        raise ValueError("언어 XML 332개, UI XML 97개와 설정 XML 2개가 필요합니다.")
    if (manifest.get("language_xml_files") != language_count
            or manifest.get("ui_xml_files") != ui_count
            or manifest.get("config_xml_files") != config_count
            or manifest.get("total_xml_files") != len(names)):
        raise ValueError("매니페스트의 구성별 파일 수가 일치하지 않습니다.")
    if not re.fullmatch(r"[a-f0-9]{64}", manifest.get("reviewed_candidate_sha256", "")):
        raise ValueError("검토한 후보의 SHA256이 없습니다.")
    source = PACKAGE / "source"
    if _is_link(source) or not source.is_dir():
        raise ValueError("source 폴더가 없거나 심볼릭 링크입니다.")
    source = source.resolve()
    actual_files = set()

    def visit_source(entry):
        if _is_link(entry) or not entry.resolve().is_relative_to(source):
            raise ValueError("source의 심볼릭 링크는 허용하지 않습니다.")
        if entry.is_dir():
            for child in sorted(entry.iterdir()):
                visit_source(child)
        elif entry.is_file():
            actual_files.add(entry.relative_to(source).as_posix())
        else:
            raise ValueError("source의 일반 파일/폴더가 아닙니다: " + str(entry))

    visit_source(source)
    if actual_files != set(source_names):
        missing = sorted(set(source_names) - actual_files)
        extra = sorted(actual_files - set(source_names))
        raise ValueError("source 파일 목록이 다릅니다. 누락=%s 추가=%s" % (missing, extra))
    verified = []
    total_loc_strings = 0
    for record in records:
        name = record["path"]
        source_name = record.get("source_path", name)
        path = source.joinpath(*PurePosixPath(source_name).parts)
        if not path.resolve().is_relative_to(source):
            raise ValueError("source 밖의 경로입니다: " + name)
        data = path.read_bytes().replace(b"\r\n", b"\n")
        facts = xml_facts(data)
        for key, value in facts.items():
            if record.get(key) != value:
                raise ValueError("검증값 불일치: %s (%s)" % (name, key))
        total_loc_strings += facts["loc_string_count"]
        verified.append((name, data))
    if manifest.get("loc_string_count") != total_loc_strings:
        raise ValueError("LOC_STRING 총수가 기준과 다릅니다.")
    return manifest, verified


def select_font(verified, font):
    """글꼴 선택은 검증된 XML의 글꼴 속성만 변경합니다."""
    family = FONT_FAMILIES[font]
    if font == "system":
        return verified
    result = []
    for name, data in verified:
        # source uses double-quoted XML attributes, validated by manifest.
        changed = re.sub(rb'\b(name|font|fontName)="Gulim"',
                         lambda match: match[1] + b'="' + family.encode('ascii') + b'"', data)
        before, after = ET.fromstring(data), ET.fromstring(changed)
        before_nodes = list(before.iter())
        after_nodes = list(after.iter())
        if len(before_nodes) != len(after_nodes):
            raise ValueError("글꼴 변환 후 XML 노드 수가 변경되었습니다: " + name)
        for old, new in zip(before_nodes, after_nodes):
            if old.tag != new.tag or old.text != new.text or old.tail != new.tail:
                raise ValueError("글꼴 외의 XML 본문이 변경되었습니다: " + name)
            allowed = {"font": {"name"}, "BFFont": {"name", "font"},
                       "appearance": {"fontName"}, "textEdit": {"fontName"}}.get(old.tag, set())
            for key in set(old.attrib) | set(new.attrib):
                if old.get(key) != new.get(key):
                    if not (key in allowed and old.get(key) == FONT_FAMILIES['system']
                            and new.get(key) == family):
                        raise ValueError("글꼴 외의 속성이 변경되었습니다: " + name)
        result.append((name, changed))
    return result


def load_legacy_sources():
    """현재 lang/config의 일반 파일을 경로만 검사하고 바이트 그대로 읽습니다.

    매니페스트, 파일 개수, 해시, XML 구문 및 줄바꿈 변환에 의존하지 않습니다.
    디렉터리 링크도 순회 전에 거부하여 저장소 밖 파일이나 순환을 방지합니다.
    """
    repository = REPOSITORY.resolve()
    files = []
    seen = set()

    def visit(source):
        if _is_link(source) or not source.resolve().is_relative_to(repository):
            raise ValueError('기존판 경로가 링크이거나 저장소 밖입니다: ' + str(source))
        name = source.relative_to(REPOSITORY).as_posix()
        path = PurePosixPath(name)
        if (path.is_absolute() or '..' in path.parts or str(path) != name
                or '\\' in name or ':' in name or path.parts[0] not in ('lang', 'config')):
            raise ValueError('기존판 경로가 허용되지 않습니다: ' + name)
        if source.is_dir():
            for child in sorted(source.iterdir()):
                visit(child)
        elif source.is_file():
            if source.name == '.DS_Store':
                return
            if name.casefold() in seen:
                raise ValueError('기존판에 중복 경로가 있습니다: ' + name)
            seen.add(name.casefold())
            files.append((name, source.read_bytes()))
        else:
            raise ValueError('기존판 경로가 일반 파일/폴더가 아닙니다: ' + name)

    for folder in ('lang', 'config'):
        visit(REPOSITORY / folder)
    return sorted(files)


def load_base_sources(manifest):
    """기존 lang/config만 검증하여 읽습니다. UI 보완은 포함하지 않습니다."""
    records = manifest.get('base_files', [])
    if len(records) != EXPECTED_BASE_FILES:
        raise ValueError('기존 XML 기준은 정확히 364개이어야 합니다.')
    repository = REPOSITORY.resolve()
    actual = set()

    def collect(entry):
        if _is_link(entry) or not entry.resolve().is_relative_to(repository):
            raise ValueError('기존 XML 경로가 링크이거나 저장소 밖으로 나갑니다: ' + str(entry))
        if entry.is_dir():
            for child in sorted(entry.iterdir()):
                collect(child)
        elif entry.is_file() and entry.suffix.lower() == '.xml':
            actual.add(entry.relative_to(REPOSITORY).as_posix())

    for folder in ('lang', 'config'):
        collect(REPOSITORY / folder)
    names = [r['path'] for r in records]
    if actual != set(names) or len({n.casefold() for n in names}) != len(names):
        raise ValueError('기존 XML 파일 목록이 기준과 다릅니다.')
    merged = {}
    for record in records:
        name = record['path']
        path = PurePosixPath(name)
        if (path.is_absolute() or '..' in path.parts or str(path) != name
                or '\\' in name or ':' in name or path.suffix != '.xml'
                or path.parts[0] not in ('lang', 'config')):
            raise ValueError('기존 XML 경로가 허용되지 않습니다: ' + name)
        source = REPOSITORY.joinpath(*path.parts)
        if _is_link(source) or not source.resolve().is_relative_to(repository):
            raise ValueError('기존 XML 경로가 저장소 밖으로 나갑니다: ' + name)
        # Git checkout line endings differ between Windows and Linux.
        # Normalize only CRLF; original XML text and attributes are preserved.
        data = source.read_bytes().replace(b'\r\n', b'\n')
        if sha256(data) != record['sha256']:
            raise ValueError('기존 XML 해시가 기준과 다릅니다: ' + name)
        merged[name.casefold()] = (name, data)
    return sorted(merged.values())


def merge_base_sources(verified, manifest):
    merged = {n.casefold(): (n, d) for n, d in load_base_sources(manifest)}
    for name, data in verified:
        merged[name.casefold()] = (name, data)
    if len(merged) != EXPECTED_ARCHIVE_FILES:
        raise ValueError('통합 배포에는 XML 485개가 필요합니다.')
    return sorted(merged.values())


def load_addon_sources(edition):
    """선택형 애드온 XML을 경로·구문 검증 후 읽습니다."""
    if edition not in ADDON_EDITIONS:
        raise ValueError('지원하지 않는 애드온 배포판입니다: ' + edition)
    addon_dir_name, _ = ADDON_EDITIONS[edition]
    addons_root = PACKAGE / 'addons'
    if _is_link(addons_root) or not addons_root.is_dir():
        raise ValueError('addons 폴더가 없거나 심볼릭 링크입니다.')
    addon_root = addons_root / addon_dir_name
    if _is_link(addon_root) or not addon_root.is_dir():
        raise ValueError('애드온 폴더가 없거나 심볼릭 링크입니다: ' + addon_dir_name)
    resolved_root = addon_root.resolve()
    if not resolved_root.is_relative_to(PACKAGE.resolve()):
        raise ValueError('애드온 폴더가 패키지 밖으로 나갑니다: ' + addon_dir_name)
    files = []
    seen = set()

    def check_toc_duplicates(node, parent_key, rel):
        seen_children = set()
        for child in node:
            if child.tag == 'BFHelpEntry':
                entry_id = child.get('entry')
                if entry_id in seen_children:
                    raise ValueError('동일 부모(%s) 아래 중복 BFHelpEntry가 있습니다: %s (%s)' % (parent_key, rel, entry_id))
                seen_children.add(entry_id)
                check_toc_duplicates(child, entry_id or parent_key, rel)
            else:
                check_toc_duplicates(child, parent_key, rel)

    def visit(entry):
        if _is_link(entry) or not entry.resolve().is_relative_to(resolved_root):
            raise ValueError('애드온 경로가 링크이거나 범위 밖입니다: ' + str(entry))
        if entry.is_dir():
            for child in sorted(entry.iterdir()):
                visit(child)
        elif entry.is_file():
            if entry.name == '.DS_Store':
                return
            rel = entry.relative_to(resolved_root).as_posix()
            validate_addon_path(rel, edition)
            if rel.casefold() in seen:
                raise ValueError('애드온에 중복 경로가 있습니다: ' + rel)
            seen.add(rel.casefold())
            data = entry.read_bytes().replace(b'\r\n', b'\n')
            root = ET.fromstring(data)
            if root.tag == 'entries':
                check_toc_duplicates(root, '<root>', rel)
            files.append((rel, data))
        else:
            raise ValueError('애드온 경로가 일반 파일/폴더가 아닙니다: ' + str(entry))

    visit(resolved_root)
    if not files:
        raise ValueError('애드온에 XML 파일이 없습니다: ' + addon_dir_name)
    return sorted(files)


def apply_ui_weight(files, font):
    """글꼴별 UI 굵기 체계를 보정합니다.

    - system(굴림): 얇은 굴림 메뉴 UI를 보정합니다.
    - pretendard: 제목·헤더·탭·주요 메뉴 버튼(color_mainmenu 디스플레이 및 14pt 이상)은 Bold로 통일하고,
      9~12pt 알림 티커·관람객 생각·안내·저작권 문구는 Regular로 정리해 2단계 위계를 맞춥니다.
    소스 매니페스트 검증 후 수행되는 재현 가능한 변환이며 기존 동적 서식 중첩을 피합니다.
    """
    if font == 'pretendard':
        def pretendard_loc(loc_match):
            loc_id = loc_match.group(1).decode('utf-8')
            block = loc_match.group()
            if loc_id in PRETENDARD_REGULAR_LOCIDS:
                def strip_bold(font_match):
                    opening = font_match.group().index(b'>') + 1
                    body = re.sub(rb'</?b\s*>', b'', font_match.group(1))
                    return font_match.group()[:opening] + body + b'</font>'
                return re.sub(rb'<font\b(?![^>]*/>)[^>]*>(.*?)</font>', strip_bold, block, flags=re.S)

            def promote_heading(font_match):
                full = font_match.group()
                opening_end = full.index(b'>') + 1
                open_tag = full[:opening_end]
                body = font_match.group(1)
                if re.search(rb'<b(?:\s|>|/)|<font\b|%[A-Za-z_][A-Za-z0-9_]*%', body):
                    return full
                has_display_img = bool(re.search(rb'\bimage\s*=\s*"[^"]+"', open_tag))
                size_m = re.search(rb'\bsize\s*=\s*"(\d+)"', open_tag)
                size_val = int(size_m.group(1)) if size_m else 0
                if has_display_img or size_val >= 14:
                    return open_tag + b'<b>' + body + b'</b></font>'
                return full
            return re.sub(rb'<font\b(?![^>]*/>)[^>]*>(.*?)</font>', promote_heading, block, flags=re.S)

        result = []
        for name, data in files:
            lower = name.replace('\\', '/').lower()
            if lower.startswith('lang/') and lower.endswith(PRETENDARD_UI_SUFFIXES):
                data = re.sub(
                    rb'<LOC_STRING\b[^>]*\b_locID="([^"]+)"[^>]*>.*?</LOC_STRING>',
                    pretendard_loc,
                    data,
                    flags=re.S,
                )
            result.append((name, data))
        return result

    if font != 'system':
        return files
    def bf(match):
        tag = match.group()
        if re.search(rb"""\bbold\s*=\s*(?:"[^"]*"|'[^']*')""", tag):
            return re.sub(rb"""\bbold\s*=\s*(?:"[^"]*"|'[^']*')""", b'bold="1"', tag)
        return tag.replace(b'<BFFont', b'<BFFont bold="1"', 1)
    def rich(match):
        body = match.group(1)
        # Existing partial emphasis must retain its scope. Runtime substitutions
        # may themselves contain markup, so do not wrap their enclosing font.
        if re.search(rb'<b(?:\s|>)|<font\b|%[A-Za-z_][A-Za-z0-9_]*%', body):
            return match.group()
        opening = match.group().index(b'>') + 1
        return match.group()[:opening] + b'<b>' + body + b'</b></font>'
    result = []
    for name, data in files:
        lower = name.replace('\\', '/').lower()
        if lower.startswith('ui/') and lower.endswith('.xml'):
            data = re.sub(rb'<BFFont\b[^>]*>', bf, data)
        elif lower.startswith('lang/') and lower.endswith(LANGUAGE_UI_SUFFIXES):
            data = re.sub(rb'<font\b(?![^>]*/>)[^>]*>(.*?)</font>', rich, data, flags=re.S)
        result.append((name, data))
    return result


def release_filename(release_date, font, edition='complete'):
    if date.fromisoformat(release_date).isoformat() != release_date:
        raise ValueError('릴리스 날짜는 YYYY-MM-DD 형식이어야 합니다.')
    valid_editions = ('legacy', 'complete') + tuple(ADDON_EDITIONS)
    if edition not in valid_editions or font not in FONT_FAMILIES:
        raise ValueError('지원하지 않는 배포판 또는 글꼴입니다.')
    if edition == 'legacy':
        if font != 'system':
            raise ValueError('기존판에는 글꼴 변환을 적용하지 않습니다.')
        return 'ZZZZZZKorlang' + release_date + '.z2f'
    if edition in ADDON_EDITIONS:
        if font != 'system':
            raise ValueError('애드온에는 글꼴 변환을 적용하지 않습니다.')
        _, suffix = ADDON_EDITIONS[edition]
        return 'ZZZZZZZKorlang' + release_date + suffix + '.z2f'
    suffix = '-Complete-Gulim' if font == 'system' else '-Complete-Pretendard'
    return 'ZZZZZZKorlang' + release_date + suffix + '.z2f'


def render_release_notes(release_date):
    """GitHub Releases 및 로컬 배포용 한국어 릴리즈 노트를 생성합니다."""
    if date.fromisoformat(release_date).isoformat() != release_date:
        raise ValueError('릴리스 날짜는 YYYY-MM-DD 형식이어야 합니다.')
    complete_gulim = release_filename(release_date, 'system', 'complete')
    complete_pretendard = release_filename(release_date, 'pretendard', 'complete')
    legacy_name = release_filename(release_date, 'system', 'legacy')
    bugfix_name = release_filename(release_date, 'system', 'bugfix-modernpc')
    rr_name = release_filename(release_date, 'system', 'rr-zoopedia')
    bp_name = release_filename(release_date, 'system', 'bp-zoopedia')
    optimizer_name = 'ZT2-ModernPC-Optimizer.ps1'

    lines = [
        f"# 주타이쿤 2 비공식 한국어 패치 ({release_date})",
        "",
        f"주타이쿤 2 비공식 한국어 패치 단독 릴리즈(`{release_date}`)입니다. 본편과 공식 확장팩·다운로드 팩의 한국어 번역·UI·글꼴 보정에 더해, 화석 조립 해제 버그 및 바닐라 오류 수정 애드온과 Windows 10/11 최신 PC 최적화 스크립트를 함께 제공합니다.",
        "",
        "## 배포 파일 안내 (7종)",
        "",
        "| 구분 | 파일명 | 설명 |",
        "|---|---|---|",
        f"| 보완판·굴림 (권장) | `{complete_gulim}` | 권장: 기본판 + 공식 확장팩·다운로드 팩 + UI/글꼴 크기·굵기 보정 (Windows 굴림 사용) |",
        f"| 보완판·프리텐다드 | `{complete_pretendard}` | 선택: Pretendard 글꼴 + 제목/버튼 Bold·본문/알림 Regular 2단계 굵기 체계 ([정적 TTF Regular·Bold](https://github.com/orioncactus/pretendard) 별도 설치 또는 `-Pretendard` 자동 설치) |",
        f"| 기존판 | `{legacy_name}` | 기존판: `lang`/`config` 원본 기반 (Extinct Animals·Dino Danger Pack·크레딧 등 공식 번역 역이식 포함) |",
        f"| 버그 수정·최신 PC 애드온 (권장 선택) | `{bugfix_name}` | 권장 선택: 화석 조립 해제 방지 + 바닐라 버그 수정 + 최신 PC 4K/카메라/길찾기/VRAM 최적화 |",
        f"| 주피디아 애드온·RR 바위 | `{rr_name}` | 선택: Radical Remake 바위 8토픽 가나다순 주피디아 목차 (보완판 전용) |",
        f"| 주피디아 애드온·Blue Planet 등 | `{bp_name}` | 선택: Blue Planet 및 내장 비공식 모드 80토픽 가나다순 주피디아 목차 (보완판 전용) |",
        f"| 최신 PC 최적화 스크립트 | `{optimizer_name}` | Windows 10/11 최신 PC 최적화 파워쉘 스크립트 (4GB LAA, 16:9/21:9 와이드스크린 해제, High-DPI 보정, 고성능 외장 GPU 우선 지정, 4K 포함 모니터 네이티브 해상도 자동 적용, 안티앨리어싱·DXVK 120FPS/AF 16x/SampleRateShading, `zWidescreen.z2f` 자동 호환, `-Pretendard`·`-InstallKoreanPatch`·`-Restore` 지원) |",
        "",
        "## 설치 방법",
        "",
        "1. 실행 중인 주타이쿤 2(`zt.exe`)를 종료합니다.",
        "2. 기존 한국어 패치(`*Korlang*.z2f` 등)가 있다면 백업한 뒤 게임 설치 폴더에서 빼 둡니다.",
        f"3. 기본 패치(`{complete_gulim}`, `{complete_pretendard}`, `{legacy_name}` 중 **하나만**)와 필요한 애드온(`ZZZZZZZ*`)만 `zt.exe`가 있는 폴더에 복사합니다. **`.z2f` 파일은 압축을 풀지 마십시오.**",
        f"4. `{bugfix_name}`는 보완판·기존판 모두와 함께 사용할 수 있으며 Radical Remake·Blue Planet과 충돌하지 않습니다. 주피디아 목차 애드온(`{rr_name}`, `{bp_name}`)은 보완판(`Complete-*`)을 선택한 경우에만 필요에 따라 함께 배치합니다.",
        f"5. `{complete_pretendard}`를 선택한 경우 [Pretendard 정적 TTF Regular·Bold](https://github.com/orioncactus/pretendard)를 Windows에 먼저 설치하거나 최적화 스크립트에 `-Pretendard` 옵션을 붙여 자동 설치하십시오.",
        "",
        "## 주요 버그 수정 및 최신 PC 최적화 요약",
        "",
        f"### 1. 화석 조립 해제 버그 3중 원인 해결 (`{bugfix_name}`)",
        "- **저장 상태 유실 방지**: `config/freeform_mode.xml`, `config/challenge_mode.xml`, `config/campaign_mode.xml`에서 `ZTPuzzleMgr`의 `saveable=\"true\"` 및 `configData=\"config/puzzlemgr.xml\"` 설정을 보존해 구형 모드 파일 덮어쓰기로 화석 조립 상태가 초기화되는 현상을 차단했습니다.",
        "- **판정·완료 지연 보정**: `ui/modes/modes.xml`의 `ZTPuzzleMode` 스냅 거리(`snapDistance`)를 `0.25`에서 `0.45`로 넓혀 고해상도에서 고정 실패로 나가는 현상을 줄이고, 완료 후 `autoExitDelay`를 `20`초에서 `2`초(`ZTCloningGestureMode`는 `4`초)로 단축했습니다.",
        "- **초기화 단축키 오입력 방지**: `ui/hotkeys/hotkeys.xml`의 `<puzzlemode>`에서 확인창 없이 조립을 초기화하는 `Ctrl-R`(`ZT_RESET_PUZZLE`) 단축키를 제거했습니다.",
        "",
        f"### 2. 바닐라 버그 수정 및 인게임 그래픽·UI·길찾기 개선 (`{bugfix_name}` / 보완판)",
        "- **재활용품 수거함 수익 버그 수정**: `RecyclingBin_df.xml`의 `recycle` 거래가 돈을 차감(`type=\"debit\"`)하던 오류를 `type=\"credit\"`으로 바로잡았습니다.",
        "- **고용량 VRAM 저화질 강등(`lowmem`) 및 세부 오브젝트 프리셋 수정**: `ui/options/settings.xml`의 `terrainTextureSize`·`objectTextureDetail` `lowmem`을 `2`로 고정해 2GB 초과 GPU에서 저화질로 떨어지는 문제를 방지하고, `detailObjects` `high=\"2\"`, `specularEffects`·`screenDetail` `high=\"1\"`로 프리셋을 교정했습니다.",
        "- **길찾기·카메라·기본 해상도 상향**: `config/pathfindermgr.xml` 탐색 예산을 상향하고, `config/graphics.xml` 기본값을 4K(`3840x2160`, 32비트, 안티앨리어싱 활성)로 조정했으며, `world/cameras/`(`overheadcam.xml`, `fpscam.xml`, `puzzlecam.xml`)의 줌 범위와 시야 거리를 넓혔습니다(명성 별 UI 정렬을 위해 `<frustum>`은 원본 유지).",
        "- **게임 옵션 메뉴 가짜 글꼴 그림자 제거 및 프리텐다드 굵기 체계 통일**: `ui/layout/ingameoptions.xml`의 하드코딩된 5개 가짜 그림자 위젯을 숨겨 인게임 글꼴 그림자 끄기 설정이 정상 반영되도록 수정했고, 프리텐다드판에 제목/버튼 Bold·본문/알림 Regular 2단계 굵기 체계를 적용했습니다.",
        "",
        f"### 3. Windows 10/11 최신 PC 최적화 (`{optimizer_name}`)",
        "- **지원 기능**: `zt.exe` 4GB Large Address Aware PE 패치, 16:9·21:9 와이드스크린 비율 제한 해제, Windows High-DPI 마우스 오프셋 보정(`~ HIGHDPIAWARE`), 내장 그래픽 CPU 환경을 위한 고성능 외장 GPU 우선 지정(`UserGpuPreferences`), 4K(`3840x2160`) 등 모니터 원본 네이티브 해상도 자동 적용(`-Width`/`-Height` 수동 지정 가능) 및 `options.xml` 최고 화질·안티앨리어싱 반영(기존 `uiTextShadows` 설정 보존), 32비트 DXVK(`x32\\d3d9.dll`, 기본 최대 120 FPS·2048MB VRAM·AF 16x·SampleRateShading `dxvk.conf`), `zWidescreen.z2f` 공존 시 16:9 frustum 자동 호환 병합, `-ReShade`(ReShade Vulkan 레이어 + 공식 SweetFX SMAA 후처리 안티앨리어싱 무인 설치), `-UpscaleUi`(로컬 설치 `.z2f`의 2D UI `.dds`를 Real-ESRGAN으로 4배 AI 업스케일 + `<BFRect>` 자동 보정해 `ZZZZZZZZ_LocalHD_UI.z2f` 생성), 바탕화면 원클릭 최신 패치 바로가기(`ZT2 최신 패치 적용.lnk`) 자동 생성, `-Pretendard`(Pretendard 정적 TTF Regular/Bold 자동 설치 + 프리텐다드판 선택)·`-InstallKoreanPatch`·`-Restore` 지원.",
        "- **실행 예시** (PowerShell):",
        "  ```powershell",
        f"  powershell -ExecutionPolicy Bypass -File .\\{optimizer_name}",
        f"  powershell -ExecutionPolicy Bypass -File .\\{optimizer_name} -InstallKoreanPatch",
        f"  powershell -ExecutionPolicy Bypass -File .\\{optimizer_name} -InstallKoreanPatch -Pretendard -ReShade -UpscaleUi",
        "  ```",
        "- **원상 복구(롤백)**: 백업된 `zt.exe.bak`·`options.xml.bak`·`d3d9.dll.bak`과 High-DPI·GPU 우선 지정 레지스트리, ReShade 설정, `ZZZZZZZZ_LocalHD_UI.z2f`, 원클릭 업데이터를 되돌리려면 `-Restore` 옵션을 사용하십시오.",
        "  ```powershell",
        f"  powershell -ExecutionPolicy Bypass -File .\\{optimizer_name} -Restore",
        "  ```",
        "",
        "## 출처",
        "",
        "- 초기 한국어 작업: GaMERCaT ([원 카페 글](https://cafe.naver.com/newzootycooncafe/187))",
        "- 기존 번역·배포 기반: [hijae/ZT2KorLang](https://github.com/hijae/ZT2KorLang)",
    ]
    return "\n".join(lines) + "\n"


def build_patch(verified, font="system", release_date=RELEASE_DATE, edition="complete", output_dir=None):
    output_name = release_filename(release_date, font, edition)
    target_dir = PACKAGE if output_dir is None else Path(output_dir)
    target_dir.mkdir(parents=True, exist_ok=True)
    destination = target_dir / output_name
    temporary = target_dir / (output_name + ".tmp")
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED,
                             compresslevel=9) as archive:
            for name, data in verified:
                info = zipfile.ZipInfo(name, date_time=FIXED_TIMESTAMP)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 0
                info.external_attr = 0o600 << 16
                archive.writestr(info, data, compresslevel=9)
        with zipfile.ZipFile(temporary) as archive:
            if archive.testzip() is not None:
                raise ValueError("생성한 패치의 CRC 검증에 실패했습니다.")
            if archive.namelist() != [name for name, _ in verified]:
                raise ValueError("생성한 패치의 파일 목록이 다릅니다.")
            for name, data in verified:
                if archive.read(name) != data:
                    raise ValueError("생성한 패치의 XML 내용이 다릅니다: " + name)
        temporary.replace(destination)
    finally:
        if temporary.exists():
            temporary.unlink()
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="검증만 하고 패치를 생성하지 않습니다.")
    parser.add_argument("--font", choices=tuple(FONT_FAMILIES), default="system",
                        help="기본값 system: 기존 한국어 패치의 굴림. pretendard: 별도 설치 필요.")
    parser.add_argument('--date', default=RELEASE_DATE, help='릴리스 파일명 날짜: YYYY-MM-DD')
    parser.add_argument("--edition", choices=("legacy", "complete") + tuple(ADDON_EDITIONS),
                        default="complete",
                        help="legacy: 원본 lang/config, complete: 공식 콘텐츠 보완 통합판, bugfix-modernpc: 버그 수정·최신 PC 최적화 애드온, rr-zoopedia/bp-zoopedia: 주피디아 호환 애드온")
    parser.add_argument("--output-dir", type=Path, default=None,
                        help="생성할 .z2f 파일을 저장할 디렉터리 (기본값: Korean 패키지 폴더)")
    parser.add_argument("--write-release-notes", type=Path, default=None,
                        help="지정 경로에 한국어 릴리즈 노트 마크다운을 저장합니다.")
    args = parser.parse_args()
    try:
        release_filename(args.date, args.font, args.edition)
        if args.edition == 'legacy':
            verified = load_legacy_sources()
        elif args.edition in ADDON_EDITIONS:
            verified = load_addon_sources(args.edition)
        else:
            manifest, verified = validate_sources()
            print("검증 완료: XML %d개, LOC_STRING %d개" % (len(verified), manifest["loc_string_count"]))
            verified = select_font(verified, args.font)
            verified = merge_base_sources(verified, manifest)
            verified = apply_ui_weight(verified, args.font)
        print("배포판: %s, 파일 %d개" % (args.edition, len(verified)))
        if args.write_release_notes is not None:
            args.write_release_notes.parent.mkdir(parents=True, exist_ok=True)
            notes = render_release_notes(args.date)
            args.write_release_notes.write_bytes(notes.encode("utf-8"))
            print("릴리즈 노트 저장 완료: " + str(args.write_release_notes))
        if not args.check:
            destination = build_patch(verified, args.font, args.date, args.edition,
                                      output_dir=args.output_dir)
            print("생성 완료: " + destination.name)
            print("SHA256: " + sha256(destination.read_bytes()))
    except (OSError, ValueError, KeyError, ET.ParseError, zipfile.BadZipFile) as error:
        print("빌드 실패: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
