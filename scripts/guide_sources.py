"""Stage a private native guide target from the live UI. Never edit product sources.
Fail on missing anchors and changed button counts instead of silently dropping hooks.
"""
from pathlib import Path
import re,shutil,sys
root=Path(__file__).resolve().parents[1]
out=root/'build/native-guide/package'
out.mkdir(parents=True,exist_ok=True)
shutil.copy2(root/'Package.swift',out/'Package.swift')
for base in ['Sources','Tests']:
    src=root/base
    for f in src.rglob('*'):
        if f.is_file():
            dest=out/f.relative_to(root)
            dest.parent.mkdir(exist_ok=True,parents=True)
            if not dest.exists() or f.read_bytes()!=dest.read_bytes():shutil.copy2(f,dest)
    for f in (out/base).rglob('*.swift'):
        if not (root/f.relative_to(out)).exists(): f.unlink()
base=out/'Sources/SnapPin'
def file(name):
    global p,s
    p=base/((name if '/' in name else 'UI/'+name)+'.swift')
    s=p.read_text()
def save():p.write_text(s)
def sub(a,b):
    global s
    assert a in s,(p.name,a)
    s=s.replace(a,b)
def body(name,code):
    global s
    match=re.search(r'(?m)^( *)(?:[^\n{]*\bfunc )?'+re.escape(name)+r'\([^\n]*?\{',s)
    assert match,(p.name,name)
    end=s.index('\n'+match[1]+'}',match.end())
    s=s[:match.end()]+'\n'+match[1]+'    '+code+s[end:]
def expose(*names):
    global s
    for name in names:
        s,n=re.subn(r'private ((?:final class|struct) '+name+r'\b)',r'\1',s)
        assert n==1,name
def buttons(page,ids):
    global s
    seq=ids.split()
    matches=list(re.finditer(r'(?m)^( +)Button(?=[ (]).*$',s))
    assert len(matches)==len(seq),(p.name,len(matches),len(seq))
    for m,key in reversed(list(zip(matches,seq))):
        line=m[0]
        if key=='-':continue
        code=key[1:] if key.startswith('@') else 'Book.hit("'+(key if '.' in key else page+'.'+key)+'")'
        a=re.search(r'action: (\w+)\)',line)
        if a:line=line[:a.start()]+'action: { '+code+'; '+a[1]+'() })'+line[a.end():]
        else:
            assert ' {' in line,line
            line=line.replace(' {',' { '+code+'; ',1)
        s=s[:m.start()]+line+s[m.end():]
def bindings(page,keys):
    for key,num in keys.items():
        sub('$'+key,'$'+key+'.guided("'+page+'.'+str(num)+'")')
def route(name,page):body(name,'Book.open("'+page+'")')
def simulate(name):body(name,'Book.notice()')

file('Services/HistoryManager')
sub('static let shared = HistoryManager()', 'static let shared = HistoryManager(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))')
sub('        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)\n        loadMetadata()', '')
s=s[:s.index('        storage.async',s.index('func record('))]+'        return item\n    }\n\n'+s[s.index('    func toggleFavorite'):]
sub('        let project = EditableCapture.enabled ? EditableCapture.draft(cgImage) : nil\n', '')
sub('        let fileURL = baseDirectory.appendingPathComponent(fileName)\n', '')
body('removeFile','pending.removeValue(forKey:item.id)')
body('saveMetadata','return')
save()
file('Services/AIChatSessionStore');sub('static let shared = AIChatSessionStore()', 'static let shared = AIChatSessionStore(ephemeral:true)');save()
file('Services/HotKeyManager');body('private init','');body('syncHotKeys','return');save()
file('Services/PermissionService')
body('refresh','return')
body('requestScreenRecordingPermission','hasScreenRecordingPermission = true; return true')
body('requestAccessibilityPermission','hasAccessibilityPermission = true; Book.permission(1)')
body('openScreenRecordingSettings','Book.permission(0)')
body('openAccessibilitySettings','Book.permission(1)')
save()
file('Services/SpeechService');simulate('speak');save()
file('Capture/CaptureCoordinator')
body('copyImageToPasteboard','Book.output(cgImage)')
body('presentSavePanel','Book.open("export",cgImage); return false')
body('startCapture','Book.open("region")')
save()
file('SettingsWindow');expose('SettingsRootView')
s=s.replace('        Form {','        ScrollViewReader { proxy in\n        Form {',1)
sub('    }\n\n    private func updateLaunchAtLogin', """        .onReceive(NotificationCenter.default.publisher(for: .init("GuideTour.general"))) { _ in
            proxy.scrollTo("format", anchor: .center)
        }
        }
    }

    private func updateLaunchAtLogin""")
sub('                if settings.defaultSaveFormat == .jpeg {',"""                .background(TourAnchor(key:"format",action:{}))
                .id("format")
                if settings.defaultSaveFormat == .jpeg {""")
sub('step: 0.05)\n                        Text("\\(Int((settings.jpegQuality', 'step: 0.05).background(TourAnchor(key:"quality",action:{}))\n                        Text("\\(Int((settings.jpegQuality')
buttons('', 'general.13 general.2 general.7 keys.6 prefs.5 access.3 access.2 - -')
sub('.id(settings.appLanguage.rawValue)', '.id(settings.appLanguage.rawValue)\n        .onChange(of:selectedTab) { _, tab in Book.tab(tab) }')
sub('(SMAppService.mainApp.status == .enabled)','false')
body('updateLaunchAtLogin','loginStatusMessage = "仅模拟登录项，不更改系统设置"')
simulate('pickSaveDirectory')
sub('UpdateCheckerService.shared.checkForUpdates(interactive: true)','Book.open("update")')
sub('OnboardingWindowController.shared.show()','Book.open("intro")')
sub('PrivacyRedactionConfigWindowController.shared.present(isFirstTime: false)','Book.open("rules")')
bindings('general',{'settings.appLanguage':0,'settings.menuBarIcon':1,'launchAtLogin':3,'settings.playFeedbackSound':4,'settings.showQuickAccessOverlay':5,'settings.quickAccessCorner':6,'settings.defaultSaveFormat':8,'settings.jpegQuality':9,'settings.maxHistoryCount':10,'settings.autoIndexHistoryOCR':11})
bindings('prefs',{'settings.enableWindowSnapping':0,'settings.enableElementSnapping':1,'settings.includeCursorInCapture':2,'settings.defaultColorFormat':3,'settings.autoCopyOCRResult':4})
bindings('pinprefs',{'settings.pinDefaultShadow':0,'settings.pinDoubleClickAction':1})
save()
file('ShortcutRecorderView');buttons('keys','@Book.shortcut(action) 7');save()
file('OnboardingWindow');expose('OnboardingRootView')
buttons('intro','10 1 2 0 8 9 5 - 7')
sub('NSWorkspace.shared.open(url)','Book.notice()')
sub('if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {',
    'if URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") != nil {')
body('mouseDown','return')
save()
file('PrivacyRedactionConfigWindow');expose('PrivacyRedactionConfigView')
buttons('rules','15 0 1 @Book.rule(category) 15 -')
bindings('rules',{'settings.customSensitiveKeywords':12});save()
file('AIProvidersSettingsTab')
sub('private var providerDetails: some View {', 'private var providerDetails: some View { ScrollViewReader { proxy in')
sub('                providerActions\n','                providerActions.id("actions")\n')
sub('        }\n        .frame(maxWidth: .infinity, maxHeight: .infinity)\n    }\n\n    private var overview',"""        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for:.init("GuideScroll.models"))) { _ in
            proxy.scrollTo("actions",anchor:.bottom)
        }
        }
    }

    private var overview""")
sub('text: $modelSearchText)','text: $modelSearchText).background(TourAnchor(key:"modelSearch",action:{}))')
buttons('providers','0 1 4 3 2 5 16 17 18 9 10 8 7 11')
sub('NSWorkspace.shared.open(keyURL)','Book.notice()')
sub('let keyURL = URL(string: keyURLStr)', 'URL(string: keyURLStr) != nil')
sub('NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)','Optional("demo-only")')
sub('text: $draftAPIKey)', 'text: .constant(draftAPIKey)).disabled(true).overlay(Color.clear.contentShape(Rectangle()).onTapGesture { Book.hit("providers.13"); Book.notice() })')
bindings('providers',{'draftCustomName':12,'draftBaseURL':14,'draftModel':15,'modelSearchText':6})
body('fetchModels','fetchedModelsByProvider[selectedProviderID] = Book.models; isModelListExpanded = true; fetchStatus = "离线示例模型"')
sub('onJumpToTranslation() }','if Book.host.player.routing { Book.open("translation") } else { onJumpToTranslation() } }')
body('runConnectionTest','testStatus = "演示模式，未请求接口"; Book.notice()')
save()
file('TranslationSettingsTab')
buttons('translation','0 2 1 2 7 6 3 4 5 11')
sub('NSWorkspace.shared.open(url)','Book.notice()')
sub('if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {',
    'if URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") != nil {')
body('fetchModelsForSlot','slotModelsCache[slot.id] = Book.models; expandedSlotID = slot.id')
body('testSlot','slotStatusMessage[slot.id] = "示例译文 · 你好，世界"')
body('checkApplePackStatus','applePackStatus = "示例状态，未检查本机语言包"')
bindings('translation',{'slotSearchText':8})
sub('settings.updateTranslationSlot(id: slot.id, providerID:', 'Book.hit("translation.9"); settings.updateTranslationSlot(id: slot.id, providerID:')
save()
file('AIChatSettingsTab')
buttons('chat','6 4 8 9 2 3')
sub('AIChatWindowController.shared.showHistoryList()','Book.open("ai")')
sub('settings.aiVisionProviderID = newID','Book.hit("chat.0"); settings.aiVisionProviderID = newID')
bindings('chat',{'settings.aiVisionReasoningEffort':1,'settings.aiVisionModel':7,'searchText':5})
body('fetchVisionModels','fetchedModels = Book.models; isListExpanded = true')
save()
file('OCRResultWindow');expose('OCRResultViewModel','OCRResultStudioView')
buttons('ocr','0 3 7 4 5 6 8 9 10 11')
sub('viewModel.accurateMode = mode','Book.hit("ocr.1"); viewModel.accurateMode = mode')
bindings('ocr',{'viewModel.findQuery':3,'viewModel.replaceQuery':3})
sub('set: { viewModel.applyLayoutMode','set: { Book.hit("ocr.2"); viewModel.applyLayoutMode')
simulate('copyText')
route('openTranslate','translate');route('openTableExtractor','table');save()
file('TableResultWindow');expose('TableResultViewModel','TableResultView')
buttons('table','7 - 1 2 3')
sub('action: viewModel.followPreview','action: { Book.hit("table.6"); viewModel.followPreview() }')
sub('viewModel.cell(rIdx, cIdx)','viewModel.cell(rIdx, cIdx).guided("table.4")')
sub('viewModel.source(viewModel.selectedTab)','viewModel.source(viewModel.selectedTab).guided("table.5")')
bindings('table',{'viewModel.selectedTab':0})
simulate('exportCSV');simulate('copyString');save()
file('TranslateResultWindow');expose('InlineTranslateCardView')
buttons('translate','0 14 2 3 16 5 6 17 7 8 10 1 9 12 13 11')
bindings('translate',{'viewModel.targetLanguage':15})
sub('        lookupQuery = sel','        Book.hit("translate.4"); lookupQuery = sel')
body('lookupWithGoogle','lookupMeaning = "示例释义 · 湖泊"; Book.notice()')
body('runTranslation','translatedText = "湖区徒步计划 · 示例译文"; Book.notice()')
body('translateWithGoogle','Book.notice()')
simulate('copyText')
sub('window?.performDrag(with: event)','return')
save()
file('AIChatWindow');expose('AIChatFloatingView')
buttons('ai','0 5 4 1 10 1 11 2 3 8 9 6 12 7')
bindings('ai',{'viewModel.draftPrompt':13})
a=s.index('        let historySnapshot')
s=s[:a]+'''        Book.hit("ai.7")
        store.appendMessage(AIChatMessage(role:.assistant,text:"演示回答 · 行程从上午 9:30 开始，下午 2 点返回码头。未请求模型。"),to:sessionID)
        isSending = false
'''+s[s.index('    }\n}',a):]
sub('无痕会话 · 发送后内容仍会交给所选模型','演示会话 · 不发送数据')
sub('window?.performDrag(with: event)','return')
save()
file('Services/BarcodeService');expose('QRResultViewModel','QRResultCardView')
buttons('qr','4 1 2 3')
bindings('qr',{'viewModel.editableText':0})
simulate('copyEditedText');simulate('openLinkIfValid')
sub('PinManager.shared.pin(cgImage: qrCG)','Book.pin(qrCG)')
sub('window?.performDrag(with: event)','return')
save()
file('BeautifyWindow');expose('BeautifyStudioView','BeautifyViewModel')
buttons('beauty','11 10 9 15 17 18 0')
bindings('beauty',{'activeTab':12,'viewModel.options.frameStyle':1,'viewModel.options.aspectRatio':2,'viewModel.options.padding':3,'viewModel.options.cornerRadius':4,'viewModel.options.shadowRadius':5,'viewModel.options.watermark.mode':6,'viewModel.options.watermark.layout':7})
body('pickWatermarkImage','watermarkCGImage = NSApp.applicationIconImage.cgImage(forProposedRect:nil,context:nil,hints:nil); watermarkImageName = "PeekatShot.png"; rerender()')
body('copyResult','if let img = renderedCGImage { Book.output(img) }')
body('saveResult','if let img = renderedCGImage { Book.open("export",img) }')
body('pinResult','if let img = renderedCGImage { Book.pin(img) }')
save()
file('CollageWindow');expose('CollageView')
buttons('collage','4 5 9 10 6 7 8')
bindings('collage',{'model.gap':2,'model.background':3})
sub('$model.horizontal','$model.horizontal.guidedChoice()')
sub('HistoryWindowController.shared.show()','Book.open("history")')
body('capture','if entries.count < 64 { entries.append(Entry(image:Book.image)) }')
body('export','if let image = Collage.render(entries.map(\\.image),horizontal:horizontal,gap:gap,background:background == 0 ? nil : CGColor(gray:background == 1 ? 1 : 0,alpha:1)) { Book.output(image) }')
save()
file('BeautifyWindow')
bindings('beauty',{'viewModel.options.windowTitle':13,'viewModel.options.watermark.text':14,'viewModel.options.watermark.fontSize':16,'viewModel.options.watermark.tileSpacing':20,'viewModel.options.watermark.angleDegrees':21})
for prop,i in [('imageScale',19),('opacity',8)]:
    sub('set: { viewModel.options.watermark.'+prop,'set: { Book.hit("beauty.'+str(i)+'"); viewModel.options.watermark.'+prop)
save()
file('TranslationSettingsTab');sub('set: { settings.updateTranslationSlot','set: { Book.hit("translation.10"); settings.updateTranslationSlot');save()
file('HistoryWindow');expose('HistoryExplorerView')
sub('@AppStorage("PeekatShotHistoryLayout")', '@State')
buttons('history','0 10 21 22 20 17 18 15 @Book.favorite() 24 25 26 23 3 1 2 4 5 6 7 8 9')
sub('NSWorkspace.shared.open(manager.baseDirectory)', 'Book.notice()')
sub('private func selectGridItem(_ item: HistoryItem) {', 'private func selectGridItem(_ item: HistoryItem) { Book.hit("history.19")')
sub('            selectedIDs = [id]\n            selectionAnchor', '            Book.hit("history.19")\n            selectedIDs = [id]\n            selectionAnchor')
bindings('history',{'query.keyword':16,'selectedIDs':19,'query.dateFilter':11,'query.favoritesOnly':12,'query.sourceApp':13})
sub('ProjectEditor.open(item: item)','Book.open("edit", HistoryManager.shared.loadCGImage(for:item))')
sub('CollageController.shared.show(items: Array(filteredItems.filter { selectedIDs.contains($0.id) }.reversed()))','CollageController.shared.entries = filteredItems.filter { selectedIDs.contains($0.id) }.reversed().compactMap { manager.loadCGImage(for:$0) }.map(CollageController.Entry.init(image:)); Book.open("collage")')
sub('NSWorkspace.shared.activateFileViewerSelecting([HistoryManager.shared.imageURL(for: item)])','Book.notice()')
save()
file('QuickAccessOverlay');expose('QuickAccessCardView')
body('mouseDragged','Book.notice()')
save()
file('Pin/PinAnnotationWindow');expose('PinAnnotationEditorView')
sub('private var toolbarView: CaptureToolbarView!', 'private(set) var toolbarView: CaptureToolbarView!')
for cb,i in [('onColorChanged',19),('onLineWidthChanged',20),('onFilledChanged',21),('onTextBackgroundChanged',22),('onBadgeBorderColorChanged',23)]:
    s,n=re.subn(cb+r': \{ \[weak self\] \w+ in',lambda m:m[0]+' Book.hit("edit.'+str(i)+'");',s)
    assert n==1
sub('onMosaicStyleChanged: { [weak self] style in','onMosaicStyleChanged: { [weak self] style in Book.style(style)')

sub('private func selectTool(_ tool: AnnotationTool) {','func selectTool(_ tool: AnnotationTool) { Book.tool(tool)')
for name,i in [('performUndo',10),('performRedo',11),('runOCR',14),('runQRCode',15)]:
    sub('private func '+name+'() {','func '+name+'() { Book.hit("edit.'+str(i)+'")')
sub('CaptureCoordinator.runOCR(img)','Book.open("ocr", img)')
sub('BarcodeService.scanAndPresent(cgImage: img)','Book.open("qr", img)')
for name,i in [('onBeautify',16),('onPin',17),('onSave',18)]:
    sub(name+': { [weak self] in',name+': { [weak self] in Book.hit("edit.'+str(i)+'");')
save()
file('Pin/PinWindowController')
sub('            activeDrag = Drag(manipulation:', '            if case .rotate = manipulation { Book.hit("pin.11") } else { Book.hit("pin.9") }\n            activeDrag = Drag(manipulation:')
for name,i in [('toggleTextSelectionMode',0),('translatePin',1),('openAnnotationEditor',2),('openBeautifier',3),('copyImage',4),('runOCR',5),('extractTable',6),('scanQRCode',7),('saveImage',8),('setZoomScale',9),('setOpacity',10),('rotateClockwise90',11),('flipHorizontal',12),('flipVertical',13),('toggleThumbnailMode',14),('toggleShadow',15),('toggleBorder',16),('setClickThrough',17),('closePin',18),('showTextBreakdown',19),('copySelectedOCRTextIfAny',20),('translateSelectedText',21)]:
    if i in [1,2,3,5,6,7,21]:
        target={1:'translate',2:'edit',3:'beauty',5:'ocr',6:'table',7:'qr',21:'translate'}[i]
        body(name,'Book.hit("pin.'+str(i)+'"); Book.open("'+target+'",currentCGImage)')
    else:
        s,n=re.subn('func '+name+r'\([^\n]*?\{',lambda m:m[0]+' Book.hit("pin.'+str(i)+'");',s)
        assert n==1,name
sub('self?.controller?.setTextSelectionMode(false)','Book.hit("pin.22"); self?.controller?.setTextSelectionMode(false)')
sub('    private var cachedOCRBoxes: [PinTextRegion]?', r'''    private var cachedOCRBoxes: [PinTextRegion]?
    func prepareTourText() {
        cachedOCRBoxes = [
        PinTextRegion(text: "湖区徒步计划", line: 0, separator: "", normalizedRect: CGRect(x: 0.44, y: 0.16, width: 0.28, height: 0.10)),
        PinTextRegion(text: "09:30 湖边散步", line: 1, separator: "\n", normalizedRect: CGRect(x: 0.44, y: 0.39, width: 0.32, height: 0.07))
        ]
    }''')
sub('    func refreshActions() {', '''    var tourTextReady: Bool { pinView.tourTextReady }
    var tourSplitButton: NSButton? {
        pinView.activeActions.arrangedSubviews.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "pin-split-text"
        }
    }
    var tourCloseButton: NSButton? {
        pinView.activeActions.arrangedSubviews.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "pin-close"
        }
    }
    var tourSplitView: NSView? { pinView.tourSplitView }
    func refreshActions() {''')
sub('    private func showTextBreakdown() {', '''    var tourTextReady: Bool { textSelectActive }
    var tourSplitView: NSView? {
        guard textBreakdown?.isShown == true else { return nil }
        return textBreakdown?.contentViewController?.view
    }
    private func showTextBreakdown() {''')
save()
file('Pin/PinTextBreakdown')
sub('Button(action: onClose) {', 'TourButton("pin.23", action: onClose) {')
save()
file('Pin/PinManager')
body('pinTextCard','if let image = Self.renderTextNoteCard(text:text) { Book.pin(image) }')
save()
file('./AppDelegate')
sub('statusItem.button?.toolTip','statusItem?.button?.toolTip')
sub('let pinCount = PinManager.shared.activePinCount','let pinCount = Book.pinCount')
sub('if PinManager.shared.hasClickThroughPins','if Book.host.pinned?.isClickThrough == true')
sub('PinManager.shared.allPinsHidden','(Book.host.pinned?.window?.isVisible != true)')
save()
file('Capture/RegionRecorderController')
sub('private func showControlBar','func showControlBar')
sub('        panel.contentView = root\n        panel.onEscape = { [weak self] in self?.cancelRecording() }\n        panel.makeKeyAndOrderFront(nil)\n        controlWindow = panel','        Book.control = root; elapsedSeconds = 0; isPaused = false; startTimer()')
sub('private var timer: Timer?', 'var timer: Timer?')
sub('        isPaused.toggle()','        Book.hit("record.0"); isPaused.toggle()')
for i,name in enumerate(['exportAsGIF','exportAsMP4','cancelRecording'],1):
    body(name,'timer?.invalidate(); Book.hit("record.'+str(i)+'"); '+('Book.back()' if i==3 else 'Book.notice()'))
save()
file('Capture/ScrollingCaptureController');expose('ScrollControlPanelState','ScrollControlHUDView')
buttons('scroll','11 6 - - 13 9 7 10 8')
bindings('scroll',{'state.direction':1});save()
file('Capture/CaptureSizeEditor')
for func,i in [('applyEditing',1),('cancelEditing',2)]:
    sub('func '+func+'() {','func '+func+'() { Book.hit("size.'+str(i)+'");')
save()
file('Capture/CaptureToolbarView')
sub('private func chooseMosaicStyle', 'func chooseMosaicStyle')
sub('private var mosaicStyle:', 'private(set) var mosaicStyle:')
sub('private func showMosaicPicker() {','func showMosaicPicker() { Book.hit(Book.host.model.page == "edit" ? "edit.25":"capture.30")')


save()
file('Capture/CaptureCanvasView')
for anchor,key in [
    ('stepHierarchy(by: mods.contains(.shift) ? 1 : -1, wraps: true)','region.1'),
    ('isFocusLocked.toggle()','region.2'),
    ('if case .idleHover = phase, chars == "v", mods.isEmpty {','region.3'),
    ('if chars == "a" && mods.contains(.command) {','region.7'),
    ('stepReview(back: mods.contains(.shift) || chars == "[")','capture.47'),
    ('if case .editing = phase, chars == "p", mods.isEmpty {','capture.48'),
    ('if document.remove(id: selID) {','capture.49')]:
    sub(anchor,anchor+' Book.hit("'+key+'")' if anchor.endswith('{') else anchor+'; Book.hit("'+key+'")')
sub('private var toolbarView: CaptureToolbarView!', 'private(set) var toolbarView: CaptureToolbarView!')
sub('func guideSize() {','func guideEndSize() { finishExactSizeEditing(apply:false) }\n    func guideSize() {')
sub('enableElementSnap: settings.enableElementSnapping','enableElementSnap: false')
sub('if settings.enableElementSnapping,','if false,')
for cb,i in [('onColorChanged',24),('onLineWidthChanged',25),('onFilledChanged',26),('onTextBackgroundChanged',27),('onBadgeBorderColorChanged',28)]:
    s,n=re.subn(cb+r': \{ \[weak self\] \w+ in',lambda m:m[0]+' Book.hit("capture.'+str(i)+'");',s)
    assert n==1
save()
file('Services/UpdateCheckerService')
sub('NSApp.activate(ignoringOtherApps: true)','')
sub('private func presentAlert','func presentAlert')
s=s[:s.index('        let response = alert.runModalWithEscape()')]+'''        Book.alert = alert
    }
}
'''
save()
# Only these views can be reached through guide controls. Redirect the
# product's output callbacks to in-memory previews and local navigation.
for name in ['HistoryWindow','AIChatWindow','Pin/PinAnnotationWindow','Pin/PinWindowController','Services/BarcodeService','OCRResultWindow','TranslateResultWindow']:
    file(name)
    s=s.replace('NSPasteboard.general','Book.clip')
    s=re.sub(r'PinManager.shared.pin\(cgImage: (\w+)(?:, historyItemID: [\w.]+)?\)',r'Book.pin(\1)',s)
    s=re.sub(r'BeautifyWindowController.shared.present\(cgImage: (\w+)\)',r'Book.open("beauty",\1)',s)
    s=re.sub(r'OCRResultWindowController.shared.present\(cgImage: (\w+), result: [^\n]*\)',r'Book.open("ocr",\1)',s)
    s=re.sub(r'^ +ToastHUD.shared.show\(L10n.t\("(Copied|Generated)[^\n]+', '        Book.notice()',s,flags=re.M)
    save()
file('Capture/CaptureSizeEditor')
sub('let editsWidth = field === widthField','let editsWidth = field === widthField; Book.hit(editsWidth ? "size.3":"size.4")')
sub('func ratioChanged() {','func ratioChanged() { defer { Book.hit("size.0") }')
save()

# Mount only the native accessory, without installing a real save panel.
file('Capture/ImageExportAccessory')
body('install','return')
sub('func controlsChanged(_ sender: NSPopUpButton?) {','func controlsChanged(_ sender: NSPopUpButton?) { if let sender, let i=[placementPicker,limitPicker,unitPicker,formatPicker].firstIndex(of:sender) {Book.hit("export."+String([3,4,6,7][i]))}')
sub('func controlTextDidChange(_ obj: Notification) {','func controlTextDidChange(_ obj: Notification) { if let field=obj.object as? NSTextField { Book.hit(field === widthField ? "export.1":field === heightField ? "export.2":"export.5") }')
save()

# Internal playback accessors only exist in the temporary guide target.
file('Capture/CaptureToolbarView')
sub('private func toggleTool(','''func tourButton(_ tool: AnnotationTool) -> NSButton? { toolButtons[tool] }
    func tourWidth(_ last: Bool) -> NSButton? { last ? widthButtons.last?.1 : widthButtons.first?.1 }
    func tourStyle(_ style: MosaicStyle) -> NSButton? { mosaicButtons[style] }
    func tourShape(_ tool: AnnotationTool) -> NSButton? { shapeButtons[tool] }
    var tourUndo: NSButton { undoButton }
    var tourRedo: NSButton { redoButton }
    private func toggleTool(''')
save()
file('Pin/PinAnnotationWindow')
sub('private var imageDisplayRect:', 'var imageDisplayRect:')
sub('private func endTextEditing(', 'func endTextEditing(')
save()
file('Capture/CaptureSizeEditor')
sub('func focusWidth() {','''func tourWidth(_ value: Int) {
        widthField.stringValue = String(value)
        updatePreview(from: widthField)
    }
    var tourField: NSView { widthField }
    func focusWidth() {''')
save()
file('Capture/ImageExportAccessory')
sub('func toggleOptions() {','func toggleOptions() { Book.hit("export.8")')
sub('func toggleRatioLock() {','func toggleRatioLock() { Book.hit("export.0")')
sub('func restoreOriginalSize() {','func restoreOriginalSize() { Book.hit("export.9")')
sub('func install(in panel:', '''func tourPicker(_ index: Int) -> NSPopUpButton { [placementPicker, limitPicker][index] }
    func tourSizeField(width: Bool) -> NSTextField { width ? widthField : heightField }
    func tourSetSize(_ value: Int, width: Bool) {
        let field = tourSizeField(width: width)
        field.stringValue = String(value)
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }
    var tourRatioLock: NSButton { lockRatio }
    var tourResetSize: NSButton { resetSize }
    func install(in panel:''')
save()
file('Services/PermissionService')
sub('    func refresh()','''    func demoStatus(_ count: Int) {
        hasScreenRecordingPermission = count >= 1
        hasAccessibilityPermission = count >= 2
    }
    func refresh()''')
save()
# Drive local SwiftUI state using the same bindings as manual interaction.
for name,page,code in [
    ('OnboardingWindow','intro','currentStep = Step(rawValue: step) ?? .welcome'),
    ('HistoryWindow','history','selectedIDs = Set(manager.items.prefix(step).map(\\.id))'),
    ('BeautifyWindow','beauty','activeTab = step == 0 ? .style : .watermark'),
    ('ShortcutRecorderView','keys','if action == .capture { isRecording = step == 1 }'),
    ('AIProvidersSettingsTab','providers','if step == 0 { isModelListExpanded = false; modelSearchText = "" } else { fetchModels(); modelSearchText = step == 2 ? "vision" : "" }'),
    ('TranslationSettingsTab','translation','if let slot = settings.translationSlots.first { if step == 0 { expandedSlotID = nil; slotStatusMessage = [:] } else if step == 1 { fetchModelsForSlot(slot) } else { testSlot(slot) } }'),
    ('AIChatSettingsTab','chat','if step == 0 { isListExpanded = false; searchText = "" } else { fetchVisionModels(); searchText = step == 2 ? "vision" : "" }'),
]:
    file(name)
    a=s.index('    var body: some View {')
    b=s.index('\n    }',a)
    s=s[:b]+'''
        .onReceive(NotificationCenter.default.publisher(for: .init("GuideTour.'''+page+'''"))) { event in
            guard let step = event.object as? Int else { return }
            '''+code+'''
        }'''+s[b:]
    save()
file('Pin/PinAnnotationWindow')
sub('func selectTool(_ tool: AnnotationTool) {','''func tourClear() { endTextEditing(commit:false); document.clear(); selectTool(.select) }
    var tourItems:[AnnotationItem] { document.items }
    func selectTool(_ tool: AnnotationTool) {''')
save()
file('Capture/CaptureCanvasView')
sub('private var sizeEditor: CaptureSizeEditor?', 'var tourEditor: CaptureSizeEditor? { sizeEditor }\n    private var sizeEditor: CaptureSizeEditor?')
save()

# Keep tour targets attached to the original controls, regardless of toolbar width.
file('Capture/CaptureToolbarView')
sub('private func buildMainBar() {','''private(set) var tourActions = [String:NSButton]()
    private func buildMainBar() {''')
for button,key in [('moreBtn','more'),('aiBtn','ai'),('transBtn','translate'),('ocrBtn','ocr'),('scrollBtn','scroll'),('recBtn','record'),('saveBtn','export'),('pinBtn','pin'),('copyBtn','copy'),('cancelBtn','cancel')]:
    anchor='stack.addArrangedSubview('+button+')'
    sub(anchor,anchor+'; tourActions["'+key+'"] = '+button)
sub('stack.insertArrangedSubview(redactBtn, at: insertIndex)', 'stack.insertArrangedSubview(redactBtn, at: insertIndex); tourActions["mask"] = redactBtn')
sub('        hideHoverTip()\n        let menu = NSMenu()','''        hideHoverTip()
        let menu = tourMoreMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
    }

    func tourMoreMenu() -> NSMenu {
        let menu = NSMenu()''')
sub('        menu.addItem(beautify)\n\n        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)', '        menu.addItem(beautify)\n        return menu')
save()
file('QuickAccessOverlay')
sub('let actionBar = NSStackView(views: [pinBtn','tourButtons = [pinBtn, annotateBtn, translateBtn, ocrBtn, saveBtn]\n        let actionBar = NSStackView(views: [pinBtn')
sub('class QuickAccessCardView: NSVisualEffectView {','class QuickAccessCardView: NSVisualEffectView {\n    private(set) var tourButtons:[NSButton]=[]')
save()
file('Capture/CaptureCanvasView')
sub('private var scanID: UUID?', '''var tourScanning:Bool {scanID != nil}
    var tourPreview:Bool {preview != nil}
    var tourRect:CGRect {selectionRect}
    private var scanID: UUID?''')
save()
# Reuse the original SwiftUI label and action in both manual and guided modes.
for name in ['HistoryWindow','OCRResultWindow','AIChatWindow','BeautifyWindow','TranslateResultWindow','CollageWindow','AIProvidersSettingsTab','AIChatSettingsTab','TranslationSettingsTab','TableResultWindow','SettingsWindow','PrivacyRedactionConfigWindow','OnboardingWindow','Capture/ScrollingCaptureController']:
    file(name)
    s=re.sub(r'(?m)^( +)Button \{ Book.hit\("([a-z]+\.\d+)"\);',r'\1TourButton("\2") { Book.hit("\2");',s)
    s=re.sub(r'(?m)^( +)Button\((L10n.t\([^\n]*?\))\) \{ Book.hit\("([a-z]+\.\d+)"\);',r'\1TourButton("\3", \2) { Book.hit("\3");',s)
    save()
file('Capture/ScrollingCaptureController')
s=re.sub(r'Button\(action: \{ Book.hit\("(scroll\.\d+)"\); (\w+)\(\) \}\) \{', r'TourButton("\1") { Book.hit("\1"); \2() } label: {',s)
save()
