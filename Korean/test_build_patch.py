"""글꼴 선택 및 매니페스트 변조 거부 검사. python -m unittest discover -s Korean"""

from collections import Counter
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import re
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
import zipfile

PACKAGE_DIR = Path(__file__).resolve().parent
if str(PACKAGE_DIR) not in sys.path:
    sys.path.insert(0, str(PACKAGE_DIR))

import build_patch as builder
import font_probe


FONT_KEYS = {'font': {'name'}, 'BFFont': {'name', 'font'},
             'appearance': {'fontName'}, 'textEdit': {'fontName'}}


def font_faces(data):
    return [node.get(key) for node in ET.fromstring(data).iter()
            for key in FONT_KEYS.get(node.tag, ()) if node.get(key)]


def font_independent_tree(data):
    root = ET.fromstring(data)
    for node in root.iter():
        for key in FONT_KEYS.get(node.tag, ()):
            if key in node.attrib:
                node.set(key, 'FONT_FAMILY')
    return ET.tostring(root, encoding='utf-8')


def extract_zoopedia_titles(files):
    titles = {}
    for name, data in files:
        if not name.lower().startswith('lang/'):
            continue
        root = ET.fromstring(data)
        for node in root.iter():
            loc = node.get('_locID')
            if loc and loc.startswith('zoopedia_') and loc.endswith(':entry'):
                titles[loc[:-6]] = (node.text or '').strip()
            if node.tag.startswith('zoopedia_'):
                entry = node.find('entry')
                if entry is not None:
                    titles[node.tag] = (entry.text or '').strip()
    return titles


def normalize_korean_title(title):
    return re.sub(r'[\s\W_]+', '', title).casefold()


class FontBuildTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest, cls.verified = builder.validate_sources()

    def test_default_has_only_system_font(self):
        faces = Counter(face for _, data in self.verified for face in font_faces(data))
        self.assertGreater(faces['Gulim'], 0)
        self.assertEqual(set(faces), {'Gulim'})

    def test_pretendard_changes_only_font_attributes(self):
        selected = builder.select_font(self.verified, 'pretendard')
        self.assertEqual([n for n, _ in selected], [n for n, _ in self.verified])
        for (name, old), (_, new) in zip(self.verified, selected):
            with self.subTest(file=name):
                self.assertEqual(font_independent_tree(old), font_independent_tree(new))
                self.assertTrue(all(face == 'Pretendard' for face in font_faces(new)))

    def test_original_explicit_font_files_are_covered(self):
        names = {n.casefold() for n, _ in self.verified}
        root = builder.PACKAGE.parent
        for path in (root / 'lang').rglob('*.xml'):
            original = path.read_bytes()
            faces = font_faces(original)
            if faces:
                self.assertIn(path.relative_to(root).as_posix().casefold(), names)

    def test_combined_archive_preserves_original_files_and_overrides(self):
        combined = dict(builder.merge_base_sources(self.verified, self.manifest))
        overlay = {n.casefold(): data for n, data in self.verified}
        self.assertEqual(len(combined), 485)
        self.assertEqual(len({n.casefold() for n in combined}), 485)
        for name, data in self.verified:
            self.assertEqual(combined[name], data)
        for record in self.manifest['base_files']:
            if record['path'].casefold() not in overlay:
                self.assertEqual(combined[record['path']],
                                 (builder.REPOSITORY / record['path']).read_bytes().replace(b'\r\n', b'\n'))

    def test_changed_original_xml_baseline_is_rejected(self):
        manifest = json.loads(json.dumps(self.manifest))
        manifest['base_files'][0]['sha256'] = '0' * 64
        with self.assertRaises(ValueError):
            builder.merge_base_sources(self.verified, manifest)

    def test_release_filename_matches_upstream_and_requested_date(self):
        self.assertEqual(builder.release_filename('2026-10-08', 'system'),
                         'ZZZZZZKorlang2026-10-08-Complete-Gulim.z2f')
        self.assertEqual(builder.release_filename('2026-10-08', 'pretendard'),
                         'ZZZZZZKorlang2026-10-08-Complete-Pretendard.z2f')
        self.assertEqual(builder.release_filename('2026-10-08', 'system', 'rr-zoopedia'),
                         'ZZZZZZZKorlang2026-10-08-Addon-RR-Zoopedia.z2f')
        self.assertEqual(builder.release_filename('2026-10-08', 'system', 'bp-zoopedia'),
                         'ZZZZZZZKorlang2026-10-08-Addon-BluePlanet-Zoopedia.z2f')
        with self.assertRaises(ValueError):
            builder.release_filename('2026-10-08', 'pretendard', 'rr-zoopedia')
        with self.assertRaises(ValueError):
            builder.release_filename('../2026-10-08', 'system')

    def test_official_titles_and_generic_dinosaur_sentence(self):
        files = dict(self.verified)
        product = ET.fromstring(files['lang/1033/pdlc1_filtertext.xml'])
        self.assertEqual(next(n for n in product.iter('LOC_STRING')
                              if n.get('_locID') == 'FilterText:s_Product_PDLC1').text,
                         'Dino Danger Pack')
        text = ''.join(ET.fromstring(files['lang/1033/CP2_gameplay_entries.xml']).itertext())
        self.assertIn('위험한 공룡을 마취', text)

    def test_font_scaling_and_existing_save_setting(self):
        locale = ET.fromstring(dict(self.verified)['config/locale.xml'])
        self.assertEqual(locale.get('MaxFontScalingResolution'), '20000')
        self.assertEqual(locale.get('disableTextEditExtension'), 'true')

    def test_toc_has_one_directory_and_consistent_download_nodes(self):
        files = dict(self.verified)
        config = ET.fromstring(files['ui/zoopedia/config.xml'])
        self.assertEqual([n.get('name') for n in config.iter('dir')],
                         ['ui/zoopedia/korean_entries'])
        toc = [(n, b) for n, b in self.verified if '/korean_entries/' in n]
        self.assertEqual(len(toc), 69)
        orders = {}
        for _, data in toc:
            for node in ET.fromstring(data).iter('BFHelpEntry'):
                entry = node.get('entry')
                order = node.get('order', entry)
                self.assertEqual(orders.setdefault(entry, order), order)
        self.assertEqual(orders['zoopedia_home'], 'zoopedia_home')
        self.assertEqual(len(orders), 668)
        for entry in ('zoopedia_elephantasian', 'zoopedia_leopardblack',
                      'zoopedia_muskox'):
            self.assertTrue(orders[entry].startswith('zoopedia_ko_'))

    def test_toc_has_no_same_file_duplicates(self):
        toc = [(n, b) for n, b in self.verified if '/korean_entries/' in n]
        toc.extend(builder.load_addon_sources('rr-zoopedia'))
        toc.extend(builder.load_addon_sources('bp-zoopedia'))
        for name, data in toc:
            root = ET.fromstring(data)
            def walk(node, parent_key):
                seen = set()
                for child in node:
                    if child.tag == 'BFHelpEntry':
                        entry_id = child.get('entry')
                        self.assertNotIn(entry_id, seen, f'{name} under {parent_key}: duplicate {entry_id}')
                        seen.add(entry_id)
                        walk(child, entry_id or parent_key)
                    else:
                        walk(child, parent_key)
            walk(root, '<root>')

    def test_heading_breaks_title_position_and_tooltip_terms(self):
        files = dict(self.verified)
        headings = []
        for name, data in self.verified:
            if not name.startswith('lang/'):
                continue
            for font in ET.fromstring(data).iter('font'):
                br = font.find('br')
                if br is not None and br.tail == '재밌는 사실':
                    self.assertTrue(font.text.endswith('에 대한'))
                    headings.append(font.text)
        self.assertEqual(len(headings), 218)
        self.assertIn('흰코뿔소에 대한', headings)
        cell_headings = 0
        for name, data in self.verified:
            if not name.startswith('lang/'):
                continue
            tree = ET.fromstring(data)
            for cell in tree.iter('cell'):
                font = cell.find('./color/font')
                if font is not None and font.find('br') is not None and font.find('br').tail == '재밌는 사실':
                    self.assertEqual(cell.get('width'), '236')
                    cell_headings += 1
        self.assertEqual(cell_headings, 218)
        toc_layout = ET.fromstring(files['ui/layout/zoopedia.xml'])
        heading = next(n for n in toc_layout.iter('UILayout') if n.get('name') == 'heading')
        self.assertEqual(heading.find('UIRegion').get('h'), '16')
        action = next(n for n in heading.iter('UIButton') if n.get('name') == 'action')
        self.assertEqual(action.find('UIRegion').get('w'), '200')
        welcome = ET.fromstring(files['lang/1033/help_entries.xml'])
        self.assertEqual(next(n.text for n in welcome if n.get('_locID') == 'zoopedia_welcome:entry'), '주타이쿤 2의 세계에 오신 것을 환영합니다.')

        self.assertNotIn('동물원 백과사전', files['lang/1033/aa_ui.xml'].decode('utf-8'))
        layout = ET.fromstring(files['ui/layout/zoopedia.xml'])
        label = next(n for n in layout.iter('UIText')
                     if n.get('name') == 'zoopedia_label')
        self.assertEqual(label.find('UIRegion').get('y'), '16')
        self.assertEqual(label.find('./UIAspect/default/BFFont').get('align'), 'center')

    def test_modular_zoopedia_addons_build_sort_and_language_mapping(self):
        combined = builder.merge_base_sources(self.verified, self.manifest)
        titles = extract_zoopedia_titles(combined)
        official_toc = [(n, b) for n, b in self.verified if '/korean_entries/' in n]
        official_orders = {}
        official_ids = set()
        for _, data in official_toc:
            for node in ET.fromstring(data).iter('BFHelpEntry'):
                entry = node.get('entry')
                official_ids.add(entry)
                if node.get('order'):
                    official_orders[entry] = node.get('order')

        with tempfile.TemporaryDirectory() as tmp_dir:
            out_dir = Path(tmp_dir)
            addon_entries = {}
            for edition, expected_count in (('rr-zoopedia', 8), ('bp-zoopedia', 80)):
                addon_files = builder.load_addon_sources(edition)
                self.assertEqual(len(addon_files), 1)
                with patch('sys.argv', ['build_patch.py', '--edition', edition,
                                        '--date', '2026-10-11', '--output-dir', str(out_dir)]), \
                     redirect_stdout(io.StringIO()):
                    self.assertEqual(builder.main(), 0)
                zpath = out_dir / builder.release_filename('2026-10-11', 'system', edition)
                self.assertTrue(zpath.exists())
                self.assertFalse((builder.PACKAGE / zpath.name).exists())
                with zipfile.ZipFile(zpath) as zf:
                    self.assertIsNone(zf.testzip())
                    self.assertEqual(zf.namelist(), [name for name, _ in addon_files])
                    for name, data in addon_files:
                        self.assertEqual(zf.read(name), data)
                root = ET.fromstring(addon_files[0][1])
                leaves = []
                def walk(node, depth):
                    for child in node:
                        self.assertEqual(child.tag, 'BFHelpEntry')
                        eid = child.get('entry')
                        order = child.get('order')
                        if list(child):
                            if depth == 0:
                                self.assertEqual(eid, 'zoopedia_home')
                            else:
                                self.assertIn(eid, official_orders)
                                self.assertEqual(order, official_orders[eid])
                            walk(child, depth + 1)
                        else:
                            self.assertIsNotNone(order)
                            self.assertRegex(order, r'^zoopedia_ko_\d{6}_\d{2}$')
                            self.assertIn(eid, titles)
                            self.assertTrue(re.search(r'[가-힣]', titles[eid]), eid)
                            self.assertNotIn(eid, official_ids)
                            leaves.append((eid, order))
                walk(root, 0)
                self.assertEqual(len(leaves), expected_count)
                addon_entries[edition] = leaves

            self.assertEqual(
                set(e for e, _ in addon_entries['rr-zoopedia'])
                & set(e for e, _ in addon_entries['bp-zoopedia']),
                set(),
            )
            merged_ordered = [
                (order, eid, titles[eid])
                for eid, order in official_orders.items()
                if 'zoopedia_ko_000002' <= order <= 'zoopedia_ko_000664'
            ]
            for edition in ('rr-zoopedia', 'bp-zoopedia'):
                for eid, order in addon_entries[edition]:
                    merged_ordered.append((order, eid, titles[eid]))
            order_keys = [o for o, _, _ in merged_ordered]
            self.assertEqual(len(order_keys), len(set(order_keys)))
            merged_ordered.sort(key=lambda item: item[0])
            for prev_item, next_item in zip(merged_ordered, merged_ordered[1:]):
                self.assertLessEqual(
                    normalize_korean_title(prev_item[2]),
                    normalize_korean_title(next_item[2]),
                    f'{prev_item} > {next_item}',
                )

    def test_integrated_language_xmls_have_no_aa_zz_conflicts(self):
        combined = dict(builder.merge_base_sources(self.verified, self.manifest))
        language_files = [n for n in combined if n.lower().startswith('lang/')]
        self.assertEqual(len(language_files), 386)

        def locs(path):
            root = ET.fromstring(combined[path])
            return {n.get('_locID'): ''.join(n.itertext()).strip()
                    for n in root.iter('LOC_STRING') if n.get('_locID')}

        for aa_path, zz_path in (
            ('lang/1033/aa_entity_foliage_rr.xml', 'lang/1033/zz_entity_foliage_rr.xml'),
            ('lang/1033/aa_xp1_entity_foliage_rr.xml', 'lang/1033/zz_xp1_entity_foliage_rr.xml'),
            ('lang/1033/aa_cp2_entity_foliage_rr.xml', 'lang/1033/zz_cp2_entity_foliage_rr.xml'),
        ):
            aa_map, zz_map = locs(aa_path), locs(zz_path)
            self.assertTrue(set(aa_map) & set(zz_map))
            for key in set(aa_map) & set(zz_map):
                self.assertRegex(zz_map[key], r'[가-힣]', f'{zz_path} {key}')

        aa_tut, cp2_tut = locs('lang/1033/aa_CP2_tutorial_text.xml'), locs('lang/1033/CP2_tutorial_text.xml')
        self.assertEqual(len(set(aa_tut) & set(cp2_tut)), 161)
        for key in set(aa_tut) & set(cp2_tut):
            self.assertEqual(aa_tut[key], cp2_tut[key], key)

        aa_ui, main_ui = locs('lang/1033/aa_ui.xml'), locs('lang/1033/ui.xml')
        self.assertEqual(len(set(aa_ui) & set(main_ui)), 1671)
        for key in set(aa_ui) & set(main_ui):
            self.assertEqual(aa_ui[key], main_ui[key], key)


class ManifestRejectionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='.test-', dir=builder.PACKAGE)
        self.package = Path(self.temp.name)
        self.workspace = builder.PACKAGE.resolve()
        shutil.copytree(builder.PACKAGE / 'source', self.package / 'source')
        self.manifest = json.loads((builder.PACKAGE / 'manifest.json').read_text(encoding='utf-8'))
        self.override = patch.object(builder, 'PACKAGE', self.package)
        self.override.start()

    def tearDown(self):
        self.override.stop()
        if not self.package.resolve().is_relative_to(self.workspace):
            raise ValueError('Test cleanup escaped its package directory')
        self.temp.cleanup()

    def save_manifest(self):
        (self.package / 'manifest.json').write_text(json.dumps(self.manifest), encoding='utf-8')

    def reject(self):
        self.save_manifest()
        with self.assertRaises((ValueError, ET.ParseError)):
            builder.validate_sources()

    def edit_record(self, edit, needs_reference=False):
        for record in self.manifest['files']:
            path = self.package / 'source' / record['source_path']
            root = ET.fromstring(path.read_bytes())
            if needs_reference:
                candidates = [(node, key) for node in root.iter()
                              for key in node.attrib if key in builder.REFERENCE_ATTRIBUTES]
                if not candidates:
                    continue
                node, key = candidates[0]
                node.set(key, 'changed-resource-reference')
            else:
                node = next((n for n in root.iter('LOC_STRING') if n.get('_locID')), None)
                if node is None:
                    continue
                edit(node)
            changed = ET.tostring(root, encoding='utf-8')
            path.write_bytes(changed)
            # Retain semantic baselines, but refresh byte fields so these tests
            # exercise ID/token/reference checks rather than just hash mismatch.
            record.update(bytes=len(changed), sha256=builder.sha256(changed))
            return
        self.fail('No suitable XML for negative test')

    def test_invalid_xml(self):
        record = self.manifest['files'][0]
        (self.package / 'source' / record['source_path']).write_bytes(b'<broken>')
        self.reject()

    def test_unregistered_file(self):
        (self.package / 'source' / 'lang/1033/unregistered.xml').write_text('<ZT2Strings/>')
        self.reject()

    def test_path_traversal(self):
        self.manifest['files'][0]['source_path'] = '../escape.xml'
        self.reject()

    def test_id_change(self):
        self.edit_record(lambda n: n.set('_locID', 'unexpected:id'))
        self.reject()

    def test_format_token_change(self):
        self.edit_record(lambda n: setattr(n, 'text', (n.text or '') + '%1s'))
        self.reject()

    def test_reference_change(self):
        self.edit_record(None, needs_reference=True)
        self.reject()

    def test_crlf_source_is_normalized_and_casefold_duplicate_rejected(self):
        self.save_manifest()
        target = self.package / 'source' / self.manifest['files'][0]['source_path']
        target.write_bytes(target.read_bytes().replace(b'\n', b'\r\n'))
        _, verified = builder.validate_sources()
        self.assertEqual(len(verified), builder.EXPECTED_FILES)

        self.manifest['files'][1]['source_path'] = self.manifest['files'][0]['source_path'].upper()
        self.reject()

    def test_source_directory_symlink_is_rejected_without_traversal(self):
        self.save_manifest()
        link_dir = self.package / 'source' / 'lang' / 'linked'
        link_dir.symlink_to(self.package)
        with self.assertRaises(ValueError):
            builder.validate_sources()


class ReleaseSeparationTests(unittest.TestCase):
    def test_legacy_contains_only_original_bytes(self):
        files = builder.load_legacy_sources()
        expected = {p.relative_to(builder.REPOSITORY).as_posix()
                    for folder in ('lang', 'config')
                    for p in (builder.REPOSITORY / folder).rglob('*')
                    if p.is_file() and p.name != '.DS_Store'}
        self.assertEqual({name for name, _ in files}, expected)
        for name, data in files:
            self.assertIn(name.split('/')[0], ('lang', 'config'))
            self.assertEqual(data, (builder.REPOSITORY / name).read_bytes())
        self.assertEqual(builder.release_filename('2026-10-11', 'system', 'legacy'),
                         'ZZZZZZKorlang2026-10-11.z2f')
        with self.assertRaises(ValueError):
            builder.release_filename('2026-10-11', 'pretendard', 'legacy')

    def test_legacy_cli_builds_without_manifest_or_reviewed_sources(self):
        with tempfile.TemporaryDirectory(dir=builder.PACKAGE) as directory:
            root = Path(directory)
            (root / 'lang').mkdir(); (root / 'config').mkdir()
            (root / 'lang' / 'new.xml').write_bytes(b'<invalid>\r\n')
            (root / 'config' / 'raw.bin').write_bytes(b'\x00\xff\r\n')
            with patch.object(builder, 'REPOSITORY', root), patch.object(builder, 'PACKAGE', root), \
                 patch.object(builder, 'validate_sources', side_effect=AssertionError('must not validate')), \
                 patch.object(builder, 'load_base_sources', side_effect=AssertionError('must not hash')), \
                 patch('sys.argv', ['build_patch.py', '--edition', 'legacy']), redirect_stdout(io.StringIO()):
                self.assertEqual(builder.main(), 0)
                with zipfile.ZipFile(root / builder.release_filename(builder.RELEASE_DATE, 'system', 'legacy')) as z:
                    self.assertEqual(set(z.namelist()), {'lang/new.xml', 'config/raw.bin'})
                    self.assertEqual(z.read('lang/new.xml'), b'<invalid>\r\n')
                    self.assertEqual(z.read('config/raw.bin'), b'\x00\xff\r\n')

    def test_output_dir_and_legacy_excludes_ds_store(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            repo = root / 'repo'
            pkg = root / 'pkg'
            out = root / 'out'
            (repo / 'lang/1033').mkdir(parents=True)
            (repo / 'config').mkdir(parents=True)
            pkg.mkdir()
            (repo / 'lang/.DS_Store').write_bytes(b'ignored')
            (repo / 'lang/1033/.DS_Store').write_bytes(b'ignored')
            (repo / 'lang/1033/item.xml').write_bytes(b'<ZT2Strings/>')
            (repo / 'config/locale.xml').write_bytes(b'<BFLocaleMgr/>')
            with patch.object(builder, 'REPOSITORY', repo), patch.object(builder, 'PACKAGE', pkg), \
                 patch('sys.argv', ['build_patch.py', '--edition', 'legacy', '--output-dir', str(out)]), \
                 redirect_stdout(io.StringIO()):
                self.assertEqual(builder.main(), 0)
            zname = builder.release_filename(builder.RELEASE_DATE, 'system', 'legacy')
            self.assertFalse((pkg / zname).exists())
            with zipfile.ZipFile(out / zname) as zf:
                self.assertEqual(set(zf.namelist()), {'lang/1033/item.xml', 'config/locale.xml'})

    def test_legacy_accepts_added_removed_and_modified_files(self):
        with tempfile.TemporaryDirectory(dir=builder.PACKAGE) as directory:
            root = Path(directory)
            (root / 'lang').mkdir(); (root / 'config').mkdir()
            item = root / 'lang' / 'item.xml'
            item.write_bytes(b'old')
            with patch.object(builder, 'REPOSITORY', root):
                self.assertEqual(builder.load_legacy_sources(), [('lang/item.xml', b'old')])
                item.write_bytes(b'changed\r\n')
                (root / 'config' / 'added.txt').write_bytes(b'new')
                self.assertEqual(dict(builder.load_legacy_sources()),
                                 {'lang/item.xml': b'changed\r\n', 'config/added.txt': b'new'})
                item.unlink()
                self.assertEqual(builder.load_legacy_sources(), [('config/added.txt', b'new')])

    def test_legacy_refuses_link_before_traversing(self):
        with patch.object(Path, 'is_symlink', return_value=True), \
             patch.object(Path, 'iterdir', side_effect=AssertionError('must not traverse link')):
            with self.assertRaises(ValueError):
                builder.load_legacy_sources()

    def test_weight_avoids_existing_and_runtime_nested_bold(self):
        xml = b'<r><font>plain</font><font>a<b>part</b>z</font><font>%text%</font></r>'
        result = builder.apply_ui_weight([('lang/1033/ui.xml', xml)], 'system')[0][1]
        self.assertEqual(result, b'<r><font><b>plain</b></font><font>a<b>part</b>z</font><font>%text%</font></r>')
        self.assertEqual(builder.apply_ui_weight([('lang/1033/ui.xml', xml)], 'pretendard')[0][1], xml)

    def test_weight_covers_ui2_rr_self_closing_font_and_single_quote_bold(self):
        lang_xml = b'<ZT2Strings><font name="Gulim"/><font name="Gulim">text</font></ZT2Strings>'
        for path in ('lang/1033/ui2.xml', 'lang/1033/ui_rr.xml', 'lang/1033/zzz_ui_patched_rr.xml'):
            weighted = builder.apply_ui_weight([(path, lang_xml)], 'system')[0][1]
            self.assertEqual(
                weighted,
                b'<ZT2Strings><font name="Gulim"/><font name="Gulim"><b>text</b></font></ZT2Strings>',
                path,
            )
            ET.fromstring(weighted)
            self.assertEqual(builder.apply_ui_weight([(path, lang_xml)], 'pretendard')[0][1], lang_xml)

        ui_xml = b"<UIAspect><BFFont bold='0' name=\"Gulim\"/></UIAspect>"
        ui_weighted = builder.apply_ui_weight([('ui/layout/sample.xml', ui_xml)], 'system')[0][1]
        self.assertEqual(ui_weighted, b'<UIAspect><BFFont bold="1" name="Gulim"/></UIAspect>')
        ET.fromstring(ui_weighted)

    def test_pretendard_typography_hierarchy_and_ingameoptions_shadows(self):
        manifest, verified = builder.validate_sources()
        selected = builder.select_font(verified, 'pretendard')
        merged = builder.merge_base_sources(selected, manifest)
        weighted = builder.apply_ui_weight(merged, 'pretendard')
        # 멱등성 확인
        self.assertEqual(builder.apply_ui_weight(weighted, 'pretendard'), weighted)

        by_name = dict(weighted)
        # ingameoptions.xml의 하드코딩된 5개 가짜 그림자 위젯이 숨겨졌는지 확인
        igo = ET.fromstring(by_name['ui/layout/ingameoptions.xml'])
        shadow_statics = [
            node for node in igo.iter('UIStatic')
            if 'shadow' in (node.get('name') or '').lower()
        ]
        self.assertEqual(len(shadow_statics), 5)
        for node in shadow_statics:
            state = node.find('UIState')
            self.assertIsNotNone(state)
            self.assertEqual(state.get('visible'), 'hidden', node.get('name'))

        # ui.xml: 타이틀/메뉴 버튼은 Bold, 9~12pt 알림·생각·저작권은 Regular, 핵심 HUD 수치는 Bold 유지
        ui_root = ET.fromstring(by_name['lang/1033/ui.xml'])
        loc_map = {s.get('_locID'): s for s in ui_root.iter('LOC_STRING')}
        for bold_id in (
            'shell:pause_game_label',
            'shell:ingameoptions_label',
            'shell:ingameoptions_mainmenu',
            'shell:ingameoptions_save',
            'mainmenu:profile_label',
            'options:videooptions',
            'zoostatus:info_tab_label',
            'shell:currentdatedisplay',
            'shell:posformat',
            'mainmenu:profile_name',
        ):
            node = loc_map[bold_id]
            self.assertIsNotNone(node.find('.//b'), f'expected bold: {bold_id}')
        for regular_id in (
            'messages:normal_format',
            'messages:good_format',
            'messages:bad_format',
            'guestthoughtformat:thought_format',
            'mainmenu:legalcopy1',
            'customer:welcome_text',
        ):
            node = loc_map[regular_id]
            self.assertIsNone(node.find('.//b'), f'expected regular: {regular_id}')
        for opt_id in (
            'shell:ingameoptions_cancel',
            'shell:ingameoptions_exit',
            'shell:ingameoptions_load',
            'shell:ingameoptions_save',
            'shell:ingameoptions_mainmenu',
        ):
            font_node = loc_map[opt_id].find('font')
            self.assertEqual(font_node.get('shadowx'), '-1', opt_id)
            self.assertEqual(font_node.get('shadowy'), '1', opt_id)

        # zoopedia.xml 및 mapselect.xml 대제목도 Bold로 통일되었는지 확인
        zoo_root = ET.fromstring(by_name['lang/1033/zoopedia.xml'])
        zoo_lbl = next(s for s in zoo_root.iter('LOC_STRING') if s.get('_locID') == 'zoopedia_label:label')
        self.assertIsNotNone(zoo_lbl.find('.//b'))

        map_root = ET.fromstring(by_name['lang/1033/mapselect.xml'])
        map_play = next(s for s in map_root.iter('LOC_STRING') if s.get('_locID') == 'mapdata:play')
        self.assertIsNotNone(map_play.find('.//b'))

        # 변경된 모든 파일의 XML 구문·본문 텍스트·포맷 토큰·중첩 <b> 없음 확인
        for (name, old), (_, new) in zip(merged, weighted):
            if old == new:
                continue
            a, b = ET.fromstring(old), ET.fromstring(new)
            self.assertEqual(''.join(a.itertext()), ''.join(b.itertext()), name)
            self.assertEqual(builder.TOKEN_PATTERN.findall(old.decode('utf-8')),
                             builder.TOKEN_PATTERN.findall(new.decode('utf-8')), name)
            self.assertFalse(any(x.findall('.//b') for x in b.iter('b')), name)

    def test_weight_scope_and_idempotence(self):
        manifest, files = builder.validate_sources()
        files = builder.merge_base_sources(files, manifest)
        weighted = builder.apply_ui_weight(files, 'system')
        self.assertEqual(builder.apply_ui_weight(weighted, 'system'), weighted)
        weighted_names = {n for (n, old), (_, new) in zip(files, weighted) if old != new}
        for required in ('lang/1033/ui2.xml', 'lang/1033/ui_rr.xml', 'lang/1033/zzz_ui_patched_rr.xml'):
            self.assertIn(required, weighted_names)
        for (name, old), (_, new) in zip(files, weighted):
            if old == new:
                continue
            a, b = ET.fromstring(old), ET.fromstring(new)
            self.assertEqual(''.join(a.itertext()), ''.join(b.itertext()), name)
            self.assertEqual(builder.TOKEN_PATTERN.findall(old.decode('utf-8')),
                             builder.TOKEN_PATTERN.findall(new.decode('utf-8')), name)
            self.assertFalse(any(x.findall('.//b') for x in b.iter('b')), name)
            if name.lower().startswith('ui/'):
                for node in a.iter('BFFont'): node.set('bold', '1')
                self.assertEqual(ET.canonicalize(ET.tostring(a, encoding='unicode')),
                                 ET.canonicalize(ET.tostring(b, encoding='unicode')), name)
            else:
                def strip_b(node):
                    for child in list(node):
                        strip_b(child)
                        if child.tag != 'b': continue
                        pos = list(node).index(child)
                        if pos: node[pos-1].tail = (node[pos-1].tail or '') + (child.text or '')
                        else: node.text = (node.text or '') + (child.text or '')
                        kids = list(child)
                        node.remove(child)
                        for offset, item in enumerate(kids): node.insert(pos+offset, item)
                        if pos+len(kids):
                            last = node[pos+len(kids)-1]
                            last.tail = (last.tail or '') + (child.tail or '')
                        else: node.text = (node.text or '') + (child.tail or '')
                strip_b(a); strip_b(b)
                self.assertEqual(ET.tostring(a), ET.tostring(b), name)

    def test_select_font_guard_and_font_probe_character_collection(self):
        with self.assertRaises(ValueError):
            builder.select_font([('lang/1033/t.xml', b'<r>name="Gulim"</r>')], 'pretendard')
        collected = font_probe.collect_probe_characters()
        for sym in ('®', '©', '–', '℗', '‘', '’', '™', '·', '°', '《', '》'):
            self.assertIn(sym, collected)
        for bad in ('\x96', '\t', '\n', ' '):
            self.assertNotIn(bad, collected)
        latin = font_probe.collect_probe_characters(
            [('lang/1033/latin.xml', '<r>é ü â \x96</r>'.encode('utf-8'))]
        )
        for ch in ('é', 'ü', 'â'):
            self.assertIn(ch, latin)
        self.assertNotIn('\x96', latin)
        self.assertFalse(font_probe.is_probe_character('\ud800'))
        self.assertFalse(font_probe.is_probe_character('\ue000'))
        with self.assertRaises(ValueError):
            font_probe.probe('Gulim', 400, '')


class Wave3IntegrationTests(unittest.TestCase):
    def test_bugfix_modernpc_addon_build_and_no_overlap(self):
        self.assertEqual(
            builder.release_filename('2026-10-11', 'system', 'bugfix-modernpc'),
            'ZZZZZZZKorlang2026-10-11-Addon-Bugfix-ModernPC.z2f',
        )
        with self.assertRaises(ValueError):
            builder.release_filename('2026-10-11', 'pretendard', 'bugfix-modernpc')

        addon_files = builder.load_addon_sources('bugfix-modernpc')
        self.assertEqual(len(addon_files), 12)
        for name, data in addon_files:
            with self.subTest(file=name):
                ET.fromstring(data)

        manifest = json.loads((builder.PACKAGE / 'manifest.json').read_text(encoding='utf-8'))
        manifest_paths = {r['path'].casefold() for r in manifest['files']}
        manifest_paths.update(r.get('source_path', r['path']).casefold() for r in manifest['files'])
        manifest_paths.update(r['path'].casefold() for r in manifest['base_files'])
        addon_paths = {name.casefold() for name, _ in addon_files}
        self.assertEqual(addon_paths & manifest_paths, set())

        with tempfile.TemporaryDirectory() as tmp_dir:
            dir1 = Path(tmp_dir) / 'run1'
            dir2 = Path(tmp_dir) / 'run2'
            for out_dir in (dir1, dir2):
                with patch('sys.argv', [
                    'build_patch.py', '--edition', 'bugfix-modernpc',
                    '--date', '2026-10-11', '--output-dir', str(out_dir),
                ]), redirect_stdout(io.StringIO()):
                    self.assertEqual(builder.main(), 0)
            zname = builder.release_filename('2026-10-11', 'system', 'bugfix-modernpc')
            z1, z2 = dir1 / zname, dir2 / zname
            self.assertTrue(z1.exists())
            self.assertFalse((builder.PACKAGE / zname).exists())
            self.assertEqual(builder.sha256(z1.read_bytes()), builder.sha256(z2.read_bytes()))
            with zipfile.ZipFile(z1) as zf:
                self.assertIsNone(zf.testzip())
                self.assertEqual(zf.namelist(), [name for name, _ in addon_files])
                for name, data in addon_files:
                    self.assertEqual(zf.read(name), data)

    def test_bugfix_modernpc_fossil_and_gameplay_invariants(self):
        files = dict(builder.load_addon_sources('bugfix-modernpc'))
        for mode_cfg in (
            'config/freeform_mode.xml',
            'config/challenge_mode.xml',
            'config/campaign_mode.xml',
        ):
            root = ET.fromstring(files[mode_cfg])
            puzzle_mgr = root.find('ZTPuzzleMgr')
            self.assertIsNotNone(puzzle_mgr, mode_cfg)
            self.assertEqual(puzzle_mgr.get('saveable'), 'true', mode_cfg)
            self.assertEqual(puzzle_mgr.get('configData'), 'config/puzzlemgr.xml', mode_cfg)

        modes_root = ET.fromstring(files['ui/modes/modes.xml'])
        puzzle_mode = next(modes_root.iter('ZTPuzzleMode'))
        self.assertGreaterEqual(float(puzzle_mode.get('snapDistance')), 0.4)
        self.assertLessEqual(int(puzzle_mode.get('autoExitDelay')), 3)
        cloning_mode = next(modes_root.iter('ZTCloningGestureMode'))
        self.assertLessEqual(int(cloning_mode.get('autoExitDelay')), 5)

        hotkeys_root = ET.fromstring(files['ui/hotkeys/hotkeys.xml'])
        puzzle_hotkeys = hotkeys_root.find('puzzlemode')
        self.assertIsNotNone(puzzle_hotkeys)
        self.assertFalse(
            any(node.get('msg') == 'ZT_RESET_PUZZLE' for node in puzzle_hotkeys.iter())
        )

        bin_root = ET.fromstring(files['entities/objects/scenery/ai/RecyclingBin_df.xml'])
        recycle_tx = [n for n in bin_root.iter('ZTTransaction') if n.get('name') == 'recycle']
        self.assertEqual(len(recycle_tx), 1)
        self.assertEqual(recycle_tx[0].get('type'), 'credit')
        self.assertTrue(
            any(n.get('tokenKey') == 't_EmptyRecyclingBin' for n in bin_root.iter('ZTStaffRequestData'))
        )

        settings_root = ET.fromstring(files['ui/options/settings.xml'])
        for tag, attr, expected in (
            ('terrainTextureSize', 'lowmem', '2'),
            ('objectTextureDetail', 'lowmem', '2'),
            ('detailObjects', 'high', '2'),
            ('specularEffects', 'high', '1'),
            ('screenDetail', 'high', '1'),
        ):
            node = settings_root.find('.//' + tag)
            self.assertIsNotNone(node, tag)
            self.assertEqual(node.get(attr), expected, f'{tag}@{attr}')

        gfx_root = ET.fromstring(files['config/graphics.xml'])
        self.assertEqual(gfx_root.get('screenWidth'), '3840')
        self.assertEqual(gfx_root.get('screenHeight'), '2160')
        self.assertEqual(gfx_root.get('antiAliasing'), 'true')
        self.assertEqual(gfx_root.get('screenDepth'), '32')

    def test_validate_addon_path_rejects_disallowed_paths(self):
        for bad_path in (
            'config/locale.xml',
            'config/imeui.xml',
            'lang/1033/ui.xml',
            'ui/zoopedia/config.xml',
            '../escape.xml',
            'bin/d3d9.dll',
        ):
            with self.subTest(path=bad_path), self.assertRaises(ValueError):
                builder.validate_addon_path(bad_path, 'bugfix-modernpc')

    def test_write_release_notes_cli(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            notes_path = Path(tmp_dir) / 'notes' / 'release_notes.md'
            out_dir = Path(tmp_dir) / 'out'
            with patch('sys.argv', [
                'build_patch.py', '--edition', 'legacy', '--check',
                '--date', '2026-12-08', '--output-dir', str(out_dir),
                '--write-release-notes', str(notes_path),
            ]), redirect_stdout(io.StringIO()):
                self.assertEqual(builder.main(), 0)
            self.assertTrue(notes_path.exists())
            self.assertFalse(out_dir.exists())
            content = notes_path.read_text(encoding='utf-8')
            expected_files = (
                'ZZZZZZKorlang2026-12-08-Complete-Gulim.z2f',
                'ZZZZZZKorlang2026-12-08-Complete-Pretendard.z2f',
                'ZZZZZZKorlang2026-12-08.z2f',
                'ZZZZZZZKorlang2026-12-08-Addon-Bugfix-ModernPC.z2f',
                'ZZZZZZZKorlang2026-12-08-Addon-RR-Zoopedia.z2f',
                'ZZZZZZZKorlang2026-12-08-Addon-BluePlanet-Zoopedia.z2f',
                'ZT2-ModernPC-Optimizer.ps1',
            )
            for fname in expected_files:
                self.assertIn(fname, content)
            self.assertIn('화석', content)
            self.assertIn('최신 PC', content)
            self.assertIn('-Restore', content)

    def test_modern_pc_optimizer_ps1_integrity(self):
        ps1_path = builder.PACKAGE / 'ZT2-ModernPC-Optimizer.ps1'
        raw = ps1_path.read_bytes()
        self.assertTrue(raw.startswith(b'\xef\xbb\xbf'))
        self.assertIn(b'\r\n', raw)
        self.assertNotIn(b'\n', raw.replace(b'\r\n', b''))
        text = raw.decode('utf-8-sig')
        self.assertNotIn('\ufffd', text)
        for token in (
            '0x0020',
            '0x40',
            '0x33',
            '0xFB',
            '0x3F',
            '0x4F',
            'HIGHDPIAWARE',
            'UserGpuPreferences',
            'GpuPreference=2;',
            '$MaxFps = 120',
            'Get-RecommendedGameResolution',
            'Width = 3840',
            'Height = 2160',
            'HasAttribute("uiTextShadows")',
            'Sync-WidescreenCameraCompat',
            'ZZZZZZZZ_WidescreenCamCompat.z2f',
            'Install-PretendardFonts',
            'Pretendard-Regular.ttf',
            'Pretendard-Bold.ttf',
            'AddFontResourceW',
            '-Pretendard',
            '-ReShade',
            'Install-ReShadeVulkanSmaa',
            'SMAA@SMAA.fx',
            'ReShadePreset.ini',
            'TutorialProgress=4',
            'Install-OneClickDesktopUpdater',
            'ZT2-OneClick-Update.bat',
            '-SkipDesktopUpdater',
            '-UpscaleUi',
            'Invoke-LocalHdUiUpscaler',
            '$isUnderTemp',
            'ZT2-HD-UI-Upscaler.ps1',
            'ZZZZZZZZ_LocalHD_UI.z2f',
            '"antiAliasing" = "true"',
            'd3d9.maxAvailableMemory = 2048',
            'd3d9.samplerAnisotropy = 16',
            'd3d9.forceSampleRateShading = True',
            '-Restore',
            '-InstallKoreanPatch',
        ):
            self.assertIn(token, text)
        self.assertRegex(text, r'(?s)0xFB.*0x40.*0x33.*0x33.*0x3F.*0x4F')
        self.assertFalse(any(
            0x1F300 <= ord(ch) <= 0x1FAFF or 0x2600 <= ord(ch) <= 0x27BF or ord(ch) == 0xFE0F
            for ch in text
        ))
        banned_words = (
            '\uc2dc\ubc1c', '\uc528\ubc1c', '\ubcd1\uc2e0',
            '\uac1c\uc0c8\ub07c', '\uc874\ub098', '\uc9c0\ub784',
        )
        for bad_word in banned_words:
            self.assertNotIn(bad_word, text)

    def test_hd_ui_upscaler_ps1_integrity(self):
        ps1_path = builder.PACKAGE / 'ZT2-HD-UI-Upscaler.ps1'
        raw = ps1_path.read_bytes()
        self.assertTrue(raw.startswith(b'\xef\xbb\xbf'))
        self.assertIn(b'\r\n', raw)
        self.assertNotIn(b'\n', raw.replace(b'\r\n', b''))
        text = raw.decode('utf-8-sig')
        self.assertNotIn('\ufffd', text)
        self.assertNotIn('-flist', text)
        for token in (
            'realesrgan-x4plus-anime',
            'BleedTransparentRgb',
            'MergeUpscaledAlpha',
            'Select-WorkingRealEsrganGpu',
            'Update-UiXmlBFRects',
            'Scale-BFRectNode',
            'ZZZZZZZZ_LocalHD_UI.z2f',
            '"-dx9"',
            '"DXT5"',
            '"--ignore-srgb"',
            '"R8G8B8A8_UNORM_SRGB"',
            '"-srgbi"',
            '"-sepalpha"',
            '-WorkingDirectory',
            'skinFilePrefixes',
            'skinSubdirPrefixes',
            'RestoreLosslessStructure',
            'PreserveOriginalColorTone',
            'hd_ui_cache_v2_',
            '$ForceRebuild',
            '-Clean',
        ):
            self.assertIn(token, text)
        self.assertFalse(any(
            0x1F300 <= ord(ch) <= 0x1FAFF or 0x2600 <= ord(ch) <= 0x27BF or ord(ch) == 0xFE0F
            for ch in text
        ))
        banned_words = (
            '\uc2dc\ubc1c', '\uc528\ubc1c', '\ubcd1\uc2e0',
            '\uac1c\uc0c8\ub07c', '\uc874\ub098', '\uc9c0\ub784',
        )
        for bad_word in banned_words:
            self.assertNotIn(bad_word, text)

    def test_legacy_backport_korean_coverage(self):
        lang_dir = builder.REPOSITORY / 'lang' / '1033'
        for fname in (
            'CP2_animal_entries.xml',
            'CP2_disease_messages.xml',
            'pdlc1_animal_entries.xml',
            'credits.xml',
        ):
            xml_bytes = (lang_dir / fname).read_bytes()
            text = ''.join(ET.fromstring(xml_bytes).itertext())
            self.assertRegex(text, r'[가-힣]', fname)
        xml_paths = sorted(lang_dir.glob('*.xml'))
        self.assertGreater(len(xml_paths), 300)
        for xml_path in xml_paths:
            with self.subTest(file=xml_path.name):
                ET.fromstring(xml_path.read_bytes())


if __name__ == '__main__':
    unittest.main()
