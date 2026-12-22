import Foundation
import Security
import Darwin

// The VS Code extension briefly owns a socket on failure. VoiceBar exposes no
// listener and sends/reads no bytes. Kernel-supplied peer identity is the signal.
@MainActor final class TaskSource {
  let emit: ()->Void
  private let directory = FileManager.default.temporaryDirectory.appending(path:"voicebar-vscode")
  private var watcher: DispatchSourceFileSystemObject?
  private var seen = Set<String>()
  private var pending: Task<Void,Never>?
  let hostSession:UInt32
  init(session:UInt32,emit:@escaping ()->Void) {hostSession=session; self.emit=emit}
  func start()->Bool {
    let path=directory.path
    guard mkdir(path,0o700)==0 || errno==EEXIST else {return false}
    let fd=open(path,O_EVTONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
    guard fd>=0 else {return false}
    var st=stat()
    guard fstat(fd,&st)==0,st.st_uid==getuid(),st.st_mode & 0o077 == 0 else {close(fd);return false}
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write],queue:.main)
    source.setCancelHandler {close(fd)}
    source.setEventHandler { [weak self] in self?.schedule() }
    seen=names()
    watcher=source
    source.resume()
    return true
  }
  func stop() {
    pending?.cancel()
    watcher?.cancel()
    watcher=nil
  }
  private func names() -> Set<String> {
    let list = (try? FileManager.default.contentsOfDirectory(atPath:directory.path)) ?? []
    return Set(list.prefix(128).filter { $0.count==16 && $0.allSatisfy(\.isHexDigit) })
  }
  private func schedule() {
    guard pending == nil,watcher != nil else {return}
    pending = Task { [weak self] in
      try? await Task.sleep(for:.milliseconds(80))
      guard let self,!Task.isCancelled else {return}
      pending=nil
      let next=names()
      let fresh=next.subtracting(seen)
      seen=next
      for name in fresh.prefix(8) {
        if verify(directory.appending(path:name).path) {emit();break}
      }
    }
  }
  private func verify(_ path:String)->Bool {
    var st=stat()
    guard lstat(path,&st)==0,st.st_mode & S_IFMT == S_IFSOCK,st.st_uid==getuid(),
      abs(Date().timeIntervalSince1970-Double(st.st_birthtimespec.tv_sec)) < 4 else {return false}
    var address=sockaddr_un()
    guard path.utf8.count < MemoryLayout.size(ofValue:address.sun_path) else {return false}
    address.sun_family=sa_family_t(AF_UNIX)
    address.sun_len=UInt8(MemoryLayout<sockaddr_un>.size)
    _ = withUnsafeMutableBytes(of:&address.sun_path) { dest in path.withCString { strcpy(dest.baseAddress!.assumingMemoryBound(to:CChar.self),$0) } }
    let fd=socket(AF_UNIX,SOCK_STREAM,0)
    guard fd>=0 else {return false}
    defer {close(fd)}
    guard fcntl(fd,F_SETFL,O_NONBLOCK) == 0 else {return false}
    let connected = withUnsafePointer(to:&address) {
      $0.withMemoryRebound(to:sockaddr.self,capacity:1) {connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}
    }
    var token=audit_token_t()
    var size=socklen_t(MemoryLayout<audit_token_t>.size)
    guard connected==0,getsockopt(fd,SOL_LOCAL,LOCAL_PEERTOKEN,&token,&size)==0,
      size==MemoryLayout<audit_token_t>.size,token.val.1==getuid(),
      token.val.6==hostSession else {return false}
    let attributes=[kSecGuestAttributeAudit as String:withUnsafeBytes(of:token){ Data($0) }] as CFDictionary
    var code:SecCode?, rule:SecRequirement?
    let requirement = #"anchor apple generic and identifier "com.microsoft.VSCode.helper" and certificate leaf[subject.OU] = "UBF8T346G9""#
    guard SecCodeCopyGuestWithAttributes(nil,attributes,[],&code)==0, let code,
      SecRequirementCreateWithString(requirement as CFString,[],&rule)==0,let rule,
      SecCodeCheckValidity(code,[],rule)==0 else {return false}
    return true
  }
}
