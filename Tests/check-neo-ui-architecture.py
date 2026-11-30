#!/usr/bin/env python3
"""Guard app-owned chrome against automatic system/Liquid Glass styling.

Native route, modal, list and input engines are confined to UI/. Paged TabView
engines with no native indicators are the two explicitly permitted exceptions.
This is a source architecture check, not proof of rendered/hardware behavior.
"""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1]
# Preserve line positions while ignoring comments/string literals. This handles
# ordinary and multiline Swift strings and block comments.
def code_only(text):
    pattern = r'"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|//[^\n]*|/\*[\s\S]*?\*/'
    return re.sub(pattern, lambda m: ''.join('\n' if c == '\n' else ' ' for c in m.group()), text)

owned = [
    (r'\b(?:NavigationStack|NavigationSplitView|NavigationLink|Menu|Picker|Toggle|Slider|ColorPicker|Form|List)\s*[(\{]', 'Use the Neo UI component'),
    (r'\.(?:toolbar|toolbarTitleMenu|toolbarBackground|toolbarColorScheme|navigationTitle|navigationBarTitleDisplayMode|navigationDestination|sheet|fullScreenCover|popover|alert|confirmationDialog|contextMenu|searchable|interactiveDismissDisabled|swipeActions)\s*[(\{]', 'Use the Neo UI modifier'),
    (r'\.buttonStyle\s*\(\s*\.(?:automatic|plain|bordered|borderedProminent|glass|glassProminent)\b', 'Use NeoControlStyle or a shared custom style'),
    (r'\.textFieldStyle\s*\(\s*\.roundedBorder\b', 'Use NeoTextFieldStyle'),
    (r'\.pickerStyle\s*\(', 'Use neoPickerStyle'),
    (r'\.tabItem\s*\{', 'Use NeoTabScaffold'),
]
glass = [
    (r'\.(?:ultraThinMaterial|thinMaterial|regularMaterial|thickMaterial|ultraThickMaterial)\b', 'Use an opaque Neo surface'),
    (r'\.(?:glassEffect|glassEffectContainer|glassEffectID|glassEffectTransition|hoverEffect)\s*[(\{]', 'Glass/lift effects are not part of Neo UI'),
    (r'\b(?:UIBlurEffect|UIVisualEffectView|NSVisualEffectView)\s*\(', 'Do not blur app-owned chrome'),
]
errors = []
count = 0
for file in sorted((root / 'OmnivoxNeo').rglob('*.swift')):
    code = code_only(file.read_text())
    framework = 'UI' in file.relative_to(root / 'OmnivoxNeo').parts
    for pattern, message in glass + ([] if framework else owned):
        for match in re.finditer(pattern, code):
            line = code[:match.start()].count('\n') + 1
            errors.append(f'{file.relative_to(root)}:{line}: {message}: {match.group().strip()}')
    if not framework and re.search(r'\bTabView\s*\(', code):
        allowed = file.name in {'NeoAppLauncherGrid.swift', 'SecuritySetupGuidanceView.swift'}
        hidden = '.tabViewStyle(.page(indexDisplayMode: .never))' in code
        if not (allowed and hidden): errors.append(f'{file.relative_to(root)}: native TabView chrome is not permitted')
    count += 1
for file in [root / 'OmnivoxNeo-Info.plist', root / 'OmnivoxNeo.xcodeproj/project.pbxproj']:
    if file.exists() and 'UIDesignRequiresCompatibility' in file.read_text():
        errors.append(f'{file.relative_to(root)}: compatibility flags are not a UI architecture')
if errors:
    print('\n'.join(errors)); sys.exit(1)
print(f'PASS: {count} Swift files use the Neo UI boundary; no app-owned glass/material or compatibility opt-out')
