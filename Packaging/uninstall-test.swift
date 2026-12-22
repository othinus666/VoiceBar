// Removes only the just-installed test binary after packaging verification.
// Never opens or deletes the user's container, settings, or original audio.
import AppKit
import Foundation
let target = URL(fileURLWithPath: "/Applications/VoiceBar.app")
let manager = FileManager.default
let build = URL(fileURLWithPath: manager.currentDirectoryPath).appending(path: "build/VoiceBar.app")
guard target.resolvingSymlinksInPath().path == target.path,
      Bundle(url:target)?.bundleIdentifier == "local.voicebar.VoiceBar",
      manager.contentsEqual(atPath:target.path,andPath:build.path),
      NSRunningApplication.runningApplications(withBundleIdentifier:"local.voicebar.VoiceBar").isEmpty
else { fatalError("Installed build differs or is running") }
var result: NSURL?
try manager.trashItem(at:target,resultingItemURL:&result)
print(result?.path ?? "Moved to Trash")
