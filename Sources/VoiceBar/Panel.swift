import ServiceManagement
import SwiftUI

struct Panel: View {
  @ObservedObject var c: Controller
  var availableHeight: CGFloat = 800
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.22) }
  private var route: String {
    if c.draft != nil { return "preview" }
    if c.creating { return "create" }
    return "\(c.page)/\(c.editing?.id ?? "")"
  }
  private var pageTransition: AnyTransition {
    guard !reduceMotion else { return .identity }
    let offset: CGFloat = c.page == -1 && c.draft == nil && !c.creating ? -18 : 18
    return .asymmetric(insertion: .opacity.combined(with: .offset(x: offset)), removal: .opacity)
  }

  let groups = ["系统与登录", "电源与设备", "应用与通知", "高级设置", "管理角色", "选择耳机"]
  let icons = ["moon.stars", "bolt", "app.badge", "slider.horizontal.3", "person.2"]
  let battery = Watch.snapshot() != nil
  func flag(_ key: WritableKeyPath<Policy, Bool>) -> Binding<Bool> {
    Binding(
      get: { c.policy[keyPath: key] },
      set: {
        c.policy[keyPath: key] = $0
        c.configure()
      })
  }
  private var panel: some View {
    VStack(spacing: 11) {
      HStack {
        Menu(c.pack?.displayName ?? "角色") {
          ForEach(c.packs) { p in Button(p.displayName) { c.select(p.id) } }
          Divider()
          Button("新建角色") { c.startCreation() }
          Button("导入角色…") { c.choose() }
          if let current = c.pack {
            Button("导出当前角色…") { c.export(current) }
          }
          Button("管理角色") {
            c.page = 4
            c.editing = nil
          }
        }.menuStyle(.borderlessButton).font(.headline).lineLimit(1).frame(
          maxWidth: 180, alignment: .leading
        )
        Spacer()
        Text(c.status).font(.callout).foregroundStyle(.secondary).contentTransition(.opacity)
      }.disabled(c.draft != nil || c.busy || c.creating)
      Divider()
      if c.busy { ProgressView("正在处理…").controlSize(.small) }
      if !c.message.isEmpty {
        HStack {
          Text(c.message).font(.caption).lineLimit(4)
          Spacer()
          Button("关闭") { c.message = "" }
        }
      }
      ZStack(alignment: .topLeading) {
        pageContent
          .id(route)
          .transition(pageTransition)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .clipped()
      .animation(motion, value: route)
      if !c.recent.isEmpty {
        Text("最近 · " + c.recent).font(.caption).lineLimit(2).foregroundStyle(.secondary)
          .contentTransition(.opacity)
      }
      Divider()
      HStack {
        Button("管理角色") {
          c.page = 4
          c.editing = nil
        }.disabled(c.draft != nil || c.creating || c.busy)
        Spacer()
        Button(c.policy.presenting ? "结束演示" : "演示模式") {
          c.policy.presenting.toggle()
          c.configure()
        }
        Button(c.policy.paused ? "恢复" : "暂停") {
          c.policy.paused.toggle()
          c.configure()
        }
        .help("暂停角色语音，保留系统原声")
        Button("退出") { NSApp.terminate(nil) }
      }
    }
    .buttonStyle(.plain).toggleStyle(.switch).controlSize(.regular).tint(.pink)
    .onChange(of: c.page, initial: true) {
      if c.page == 5 { c.reloadChoices() } else { c.closeChoices() }
    }
    .onDisappear { c.closeChoices() }
    .animation(motion, value: c.busy)
    .animation(motion, value: c.message)
    .animation(motion, value: c.recent)
    .animation(motion, value: c.status)
    .animation(motion, value: c.policy.selected)
    .animation(motion, value: c.packs.count)
    .animation(motion, value: c.policy.apps.count)
    .animation(motion, value: c.policy.meetings.count)
    .padding(14)
    .frame(width: 342)
    .frame(maxHeight: min(640, availableHeight * 0.8), alignment: .top)
    .fixedSize(horizontal: false, vertical: true)
    .background(
      NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        ? Color(nsColor: .windowBackgroundColor) : Color.clear
    )
  }
  var body: some View {
    let names = c.packs.map(\.displayName).joined(separator: "、")
    return
      panel
      .alert(
        "删除角色？",
        isPresented: Binding(get: { c.deleting != nil }, set: { if !$0 { c.deleting = nil } })
      ) {
        Button("删除", role: .destructive) { if let p = c.deleting { c.remove(p.id) } }
        Button("取消", role: .cancel) {}
      } message: {
        Text((c.deleting?.displayName ?? "") + " 的本地副本将被删除。")
      }
      .alert("清除数据并准备卸载？", isPresented: $c.clearing) {
        Button("清除", role: .destructive) { c.clear() }
        Button("取消", role: .cancel) {}
      } message: {
        Text(
          "将停止播放、注销登录项，删除偏好、名单和角色副本（" + names + "）。原文件保留。"
        )
      }
  }
  @ViewBuilder private var pageContent: some View {
    if c.draft != nil {
      VStack(spacing: 10) { preview }
    } else if c.creating {
      creation
    } else if c.packs.isEmpty && c.page == -1 {
      welcome
    } else {
      VStack(alignment: .leading, spacing: 10) {
        if groups.indices.contains(c.page) {
          Button {
            if c.editing != nil {
              c.editing = nil
            } else {
              c.page = c.page == 5 ? c.pickerOrigin : -1
            }
          } label: {
            Label(c.editing?.title ?? groups[c.page], systemImage: "chevron.left")
              .font(.headline).frame(maxWidth: .infinity, alignment: .leading).contentShape(
                Rectangle())
          }
        }
        if c.editing == nil && (0...2).contains(c.page) {
          groupControls(c.page)
        }
        ViewThatFits(in: .vertical) {
          rows.fixedSize(horizontal: false, vertical: true)
          ScrollView { rows }.scrollBounceBehavior(.basedOnSize)
        }
      }
    }
  }

  private var rows: some View {
    VStack(alignment: .leading, spacing: c.page < 0 ? 4 : 13) {
      if let e = c.editing, let p = c.pack {
        editor(e, p)
      } else if c.page == -1 {
        home
      } else if c.page == 3 {
        settings
      } else if c.page == 5 {
        headphones
      } else if c.page == 4 {
        manage
      } else {
        rules
      }
    }
    .padding(.vertical, 3)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var newCharacterButton: some View {
    Button {
      c.startCreation()
    } label: {
      Label("新建角色", systemImage: "plus").frame(maxWidth: .infinity)
    }.buttonStyle(.borderedProminent).controlSize(.large)
  }

  private var welcome: some View {
    VStack(spacing: 10) {
      Image(systemName: "person.wave.2.fill").font(.system(size: 28)).foregroundStyle(.pink)
        .frame(width: 54, height: 54).background(.pink.opacity(0.09), in: Circle())
      Text("创建你的第一个角色").font(.title3.bold())
      Text("先取个名字，再选几段语音。").foregroundStyle(.secondary)
      newCharacterButton.padding(.top, 5)
      Button("高级设置") { c.page = 3 }.font(.callout).foregroundStyle(.secondary)
    }.padding(.vertical, 6)
  }

  private var creation: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("新建角色").font(.title3.bold())
      TextField(
        "角色名称，例如 小音",
        text: Binding(
          get: { c.proposedName }, set: { c.proposedName = String($0.prefix(60)) }
        )
      ).textFieldStyle(.roundedBorder).controlSize(.large)
        .accessibilityLabel("角色名称")
        .onSubmit { if !c.characterName.isEmpty && !c.busy { c.choose() } }
      Text("选择一个文件夹或多条语音。支持 WAV、AIFF 和 AIF，每条最多 15 秒。")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("取消") { c.cancelCreation() }.buttonStyle(.bordered)
        Spacer()
        Button("导入语音…") { c.choose() }.buttonStyle(.borderedProminent)
          .disabled(c.characterName.isEmpty)
      }
    }.disabled(c.busy)
  }

  var home: some View {
    Group {
      HStack {
        Text("语音音量")
        Slider(value: $c.policy.volume, in: 0...1, onEditingChanged: { if !$0 { c.persist() } })
          .onChange(of: c.policy.volume) { _, _ in c.adjustVolume() }
        Text(c.policy.volume, format: .percent.precision(.fractionLength(0))).monospacedDigit()
      }
      .padding(.bottom, 6)
      ForEach(0..<4) { i in
        Button {
          c.page = i
        } label: {
          HStack {
            Image(systemName: icons[i]).foregroundStyle(.pink).frame(width: 24, height: 24)
              .background(.pink.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            Text(groups[i])
            Spacer()
            if i < 3 {
              Text(
                "\(c.policy.enabled.intersection(Event.selectable(in:i,hasBattery:battery)).count) 项开启"
              ).font(.caption)
                .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
          }.frame(minHeight: 32).contentShape(Rectangle())
        }.buttonStyle(RowPressStyle())
      }
      if c.pack == nil {
        Button("选择角色") { c.page = 4 }.buttonStyle(.borderedProminent)
      } else {
        Button {
          c.showHeadphones()
        } label: {
          HStack {
            Image(systemName: "headphones")
            Text(c.policy.strict ? "选择耳机" : "耳机设置")
            Spacer()
            Text(c.output.name).lineLimit(1).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
          }.font(.callout).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(RowPressStyle())
      }
    }
  }
  var manage: some View {
    Group {
      HStack(spacing: 8) {
        newCharacterButton
        Button {
          c.choose()
        } label: {
          Text("导入角色")
            .fontWeight(.medium)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(c.busy)
      }
      ForEach(c.packs) { p in
        HStack(spacing: 8) {
          Button {
            c.select(p.id)
          } label: {
            Label(
              p.displayName,
              systemImage: c.policy.selected == p.id ? "checkmark.circle.fill" : "circle")
              .lineLimit(1)
          }
          Spacer()
          Text("\(p.labels.count) 条").foregroundStyle(.secondary)
          Button("导出") { c.export(p) }.disabled(c.busy)
          Button("删除") { c.deleting = p }.foregroundStyle(.red).disabled(c.busy)
        }
      }
    }
  }
  @ViewBuilder var preview: some View {
    if let draft = c.draft {
      if c.creating {
        Text(draft.pack.displayName).font(.headline).lineLimit(1)
      } else {
        TextField(
          "角色名称",
          text: Binding(
            get: { c.draft?.pack.displayName ?? "" },
            set: { c.draft?.pack.displayName = String($0.prefix(60)) }))
      }
      Text("\(draft.pack.labels.count) 条 · 未分配 \(draft.pack.unassigned.count) · 导入后可编辑")
      ViewThatFits(in: .vertical) {
        previewRows(draft).fixedSize(horizontal: false, vertical: true)
        ScrollView { previewRows(draft) }
      }
      HStack {
        Button(c.creating ? "重新选择" : "取消") { c.commit(false) }
        Button(c.creating ? "创建并选用" : "导入并选用") { c.commit(true) }.buttonStyle(.borderedProminent)
          .disabled(
            draft.pack.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }
  private func previewRows(_ draft: Draft) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(draft.notes.indices, id: \.self) {
        Text(draft.notes[$0]).foregroundStyle(.orange)
      }
      ForEach(draft.pack.labels.keys.sorted(), id: \.self) { path in
        let matches = Event.allCases.filter { $0.supported && draft.pack.events[$0.id]?.contains(path) == true }
        Text(draft.pack.labels[path] ?? "")
        Text(matches.isEmpty ? "未分配" : matches.map(\.title).joined(separator: "、"))
          .foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  func list(_ meeting: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Button(meeting ? "＋ 选择会议应用…" : "＋ 选择播报应用…") { c.choose(meetingList: meeting) }
        .foregroundStyle(.pink)
      ForEach(meeting ? c.policy.meetings : c.policy.apps) { app in
        HStack {
          Text(app.id)
          Spacer()
          Button("移除") {
            if meeting {
              c.policy.meetings.removeAll { $0.id == app.id }
            } else {
              c.policy.apps.removeAll { $0.id == app.id }
            }
            c.configure()
          }
        }
      }
    }
  }
  private func groupControls(_ group: Int) -> some View {
    let available = Event.selectable(in: group, hasBattery: battery)
    let active = c.policy.enabled.intersection(available).count
    return HStack(spacing: 8) {
      Text("已开启 \(active) / \(available.count)").monospacedDigit().foregroundStyle(.secondary)
      Spacer()
      Button("全部开启") { c.setGroup(group, hasBattery: battery, enabled: true) }
        .disabled(active == available.count)
      Button("全部关闭") { c.setGroup(group, hasBattery: battery, enabled: false) }
        .disabled(active == 0)
    }.buttonStyle(.bordered).controlSize(.small)
  }
  var rules: some View {
    Group {
      if c.page == 2 {
        if !c.policy.enabled.isDisjoint(with:[.notice,.phone]) && c.accessPending {
          if #available(macOS 27.3, *) {
            if c.requestedAccess {
              Text("系统与App保护覆盖 → ＋ → VoiceBar")
              Text("选取App → 通知中心").foregroundStyle(.secondary)
              HStack {
                Button("打开隐私与安全性…") { c.showAccessSettings() }.buttonStyle(.borderedProminent)
                Button("检查授权") { c.requestBanners() }.buttonStyle(.bordered)
              }
            } else {
              Button("授权读取通知横幅…") { c.requestBanners() }.buttonStyle(.borderedProminent)
            }
          } else {
            Text("单独授权通知中心需要 macOS 27.3").foregroundStyle(.secondary)
          }
        }
        list(false)
        Toggle("仅启动后 5 秒内首次激活", isOn: flag(\.foreground))
      }
      ForEach(Event.visible(in: c.page, hasBattery: battery)) { e in
        let paths = c.pack?.paths(e) ?? []
        VStack(alignment: .leading) {
          HStack {
            Toggle(
              e.title,
              isOn: Binding(
                get: { c.policy.enabled.contains(e) },
                set: {
                  if $0 { c.policy.enabled.insert(e) } else { c.policy.enabled.remove(e) }
                  c.configure()
                })
            )
            Spacer()
            Button {
              if let path = paths.randomElement() {
                c.play(Request(event: e, entity: "", preview: path))
              }
            } label: {
              Image(systemName: "play.circle").accessibilityLabel("试听")
            }.disabled(paths.isEmpty)
            Button(paths.isEmpty ? "未绑定 ›" : "\(paths.count) 条 ›") { c.editing = e }.disabled(
              c.pack == nil)
          }

        }
      }
    }
  }
  @ViewBuilder func editor(_ e: Event, _ p: Pack) -> some View {
    if e == .ac || e == .battery {
      Toggle(
        "未绑定时复用" + (e == .ac ? "外置盘连接" : "外置盘移除"),
        isOn: Binding(
          get: { p.fallback.contains(e) },
          set: { value in
            var next = p
            if value { next.fallback.insert(e) } else { next.fallback.remove(e) }
            c.update(next)
          }))
    }
    Toggle(
      "随机播放多条（关闭时按绑定顺序取首条）",
      isOn: Binding(
        get: { !p.firstOnly.contains(e) },
        set: { on in
          var next = p
          if on { next.firstOnly.remove(e) } else { next.firstOnly.insert(e) }
          c.update(next)
        }))
    if p.firstOnly.contains(e), let first = p.paths(e).first {
      Text("首选 · " + (p.labels[first] ?? "")).font(.caption)
    }
    Text("取消全部绑定可留空。").font(.caption)
    let selected = Set(p.events[e.id] ?? [])
    ForEach(
      p.labels.keys.sorted {
        if selected.contains($0) != selected.contains($1) { return selected.contains($0) }
        return (p.labels[$0] ?? "") < (p.labels[$1] ?? "")
      }, id: \.self
    ) { path in
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Toggle(
            p.labels[path] ?? path,
            isOn: Binding(
              get: { p.events[e.id]?.contains(path) == true },
              set: { value in
                var next = p
                if value {
                  next.events[e.id, default: []].append(path)
                } else {
                  next.events[e.id]?.removeAll { $0 == path }
                }
                c.update(next)
              })
          ).toggleStyle(.checkbox)
          Spacer()
          Button("试听") { c.play(Request(event: e, entity: "", preview: path)) }
        }

      }
    }
  }
  private var headphones: some View {
    let available = c.choices.filter(\.headphones)
    let missing = c.policy.headphones.subtracting(available.map(\.uid))
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("当前输出 · " + (c.choices.first { $0.device == c.defaultDevice }?.name ?? "未识别"))
          .lineLimit(2)
        Spacer()
        Button("刷新") { c.reloadChoices() }.foregroundStyle(.pink)
      }
      Text(c.policy.strict ? "只勾选你确认的耳机。系统声音输出切到已选耳机后才会播放。" : "耳机限定已关闭。选好后请到高级设置开启限定。")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if available.isEmpty {
        Label("未检测到可确认的耳机", systemImage: "headphones")
        Text("请在系统设置的「声音 → 输出」中确认耳机已连接，再点刷新。")
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(available, id: \.device) { device in
        Toggle(
          isOn: Binding(
            get: { c.policy.headphones.contains(device.uid) },
            set: { c.approve(device, allowed: $0) })
        ) {
          VStack(alignment: .leading, spacing: 3) {
            Text(device.name)
            Text(device.device == c.defaultDevice ? "当前输出" : "已连接，未用作系统输出")
              .font(.caption).foregroundStyle(.secondary)
          }
        }.toggleStyle(.checkbox)
      }
      if !missing.isEmpty {
        Button("移除 \(missing.count) 台未连接的耳机") {
          c.policy.headphones.subtract(missing)
          c.configure()
        }.foregroundStyle(.pink)
      }
      Divider()
      Text("其他输出").font(.caption).foregroundStyle(.secondary)
      ForEach(c.choices.filter { !$0.headphones }, id: \.device) { device in
        VStack(alignment: .leading, spacing: 2) {
          Text(device.name)
          Text(device.reason).font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }
  var settings: some View {
    Group {
      Toggle(
        "登录时启动",
        isOn: Binding(
          get: { [.enabled, .requiresApproval].contains(c.login) },
          set: { on in
            Task {
              do { try await c.loginItem(on) } catch { c.message = error.localizedDescription }
            }
          }))
      if c.login == .requiresApproval { Text("登录项等待系统批准") }
      Toggle("仅选定耳机输出时播放", isOn: flag(\.strict))
      Button {
        c.showHeadphones()
      } label: {
        HStack {
          Label("选择耳机", systemImage: "headphones")
          Spacer()
          Text("已选 \(c.policy.headphones.count) 台").foregroundStyle(.secondary)
          Image(systemName: "chevron.right")
        }.contentShape(Rectangle())
      }.buttonStyle(RowPressStyle())
      Text("关闭限定后允许扬声器播放。设备切换时可能短暂外放。").font(.caption).foregroundStyle(.secondary)
      Divider()
      Toggle("指定会议应用运行时暂停", isOn: flag(\.avoid))
      list(true)
      Stepper("重复抑制  \(Int(c.policy.cooldown)) 秒", value: $c.policy.cooldown, in: 0...60).onChange(
        of: c.policy.cooldown
      ) { c.persist() }
      Divider()
      Button("清除数据并准备卸载…") { c.clearing = true }.foregroundStyle(.red).disabled(c.busy)
    }
  }
}

private struct RowPressStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        .primary.opacity(configuration.isPressed ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7)
      )
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
  }
}
