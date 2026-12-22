"""Check the local release bundle without opening any source voice packs."""
import hashlib
import pathlib
import plistlib
import subprocess

app = pathlib.Path('/Applications/VoiceBar.app')
build = pathlib.Path('build/VoiceBar.app')
expected = {
    'Contents/MacOS/VoiceBar', 'Contents/Resources/VoiceBarTemplate.svg',
    'Contents/Resources/VoiceBar.icns', 'Contents/Info.plist',
    'Contents/_CodeSignature/CodeResources'
}
nested = 'Contents/XPCServices/Observer.xpc'
expected.update(nested + '/Contents/' + f for f in ('Info.plist','MacOS/Observer','_CodeSignature/CodeResources'))
def inventory(bundle):
    files = {}
    for path in bundle.rglob('*'):
        assert not path.is_symlink(), path
        if path.is_file():
            files[str(path.relative_to(bundle))] = hashlib.sha256(path.read_bytes()).hexdigest()
    assert set(files) == expected, set(files)
    return files

observer = app/nested
subprocess.run(['codesign','--verify','--strict',observer],check=True)
assert 'runtime' in subprocess.run(['codesign','-dvvv',observer],capture_output=True,check=True,text=True).stderr
assert inventory(app) == inventory(build)
info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
assert info['LSUIElement'] and info['LSMultipleInstancesProhibited']
assert info['CFBundleIdentifier'] == 'local.voicebar.VoiceBar'
assert not {'CFBundleURLTypes','CFBundleDocumentTypes','NSAppleScriptEnabled',
            'NSMicrophoneUsageDescription','NSAppleEventsUsageDescription'}.intersection(info)
subprocess.run(['codesign','--verify','--deep','--strict',app],check=True)
entitlements = plistlib.loads(subprocess.check_output(['codesign','-d','--entitlements','-','--xml',app]))
assert entitlements == {'com.apple.security.app-sandbox':True,
                        'com.apple.security.files.user-selected.read-write':True}
details = subprocess.run(['codesign','-dvvv',app],capture_output=True,check=True,text=True).stderr
assert 'runtime' in details and 'arm64' in details
subprocess.run(['shasum','-a','256','-c','dist/VoiceBar-local-arm64.dmg.sha256'],check=True)
print(info['CFBundleIdentifier'],info['CFBundleShortVersionString'])
print(entitlements)
print('Installed build matches all eight expected files, signature and runtime OK')
