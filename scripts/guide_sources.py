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
sub('        pending[id] = cgImage','        pending[id] = cgImage')
s=s[:s.index('        storage.async',s.index('func record('))]+'        return item\n    }\n\n'+s[s.index('    func updateOCRText'):]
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
body('presentSavePanel','Book.output(cgImage); return false')
body('startCapture','Book.open("region")')
save()
file('SettingsWindow');expose('SettingsRootView')
buttons('', 'general.2 general.7 keys.4 prefs.5 access.3 access.2 - -')
sub('.id(settings.appLanguage.rawValue)', '.id(settings.appLanguage.rawValue)\n        .onChange(of:selectedTab) { _, tab in Book.tab(tab) }')
sub('(SMAppService.mainApp.status == .enabled)','false')
body('updateLaunchAtLogin','loginStatusMessage = "仅模拟登录项，不更改系统设置"')
simulate('pickSaveDirectory')
sub('UpdateCheckerService.shared.checkForUpdates(interactive: true)','Book.open("update")')
sub('OnboardingWindowController.shared.show()','Book.open("intro")')
sub('PrivacyRedactionConfigWindowController.shared.present(isFirstTime: false)','Book.open("rules")')
bindings('general',{'settings.appLanguage':0,'settings.menuBarIcon':1,'launchAtLogin':3,'settings.playFeedbackSound':4,'settings.showQuickAccessOverlay':5,'settings.quickAccessCorner':6,'settings.defaultSaveFormat':8,'settings.jpegQuality':9,'keepEditableProjects':10,'settings.maxHistoryCount':11})
bindings('prefs',{'settings.enableWindowSnapping':0,'settings.enableElementSnapping':1,'settings.includeCursorInCapture':2,'settings.defaultColorFormat':3,'settings.autoCopyOCRResult':4})
bindings('pinprefs',{'settings.pinDefaultShadow':0,'settings.pinDoubleClickAction':1})
save()
file('ShortcutRecorderView');buttons('keys','@Book.shortcut(action) 5');save()
file('OnboardingWindow');expose('OnboardingRootView')
buttons('intro','10 1 2 0 8 9 5 - 7')
sub('NSWorkspace.shared.open(url)','Book.notice()')
body('mouseDown','return')
save()
file('PrivacyRedactionConfigWindow');expose('PrivacyRedactionConfigView')
buttons('rules','15 0 1 @Book.rule(category) 15 -')
bindings('rules',{'settings.customSensitiveKeywords':12});save()
file('AIProvidersSettingsTab')
buttons('providers','0 1 4 3 2 5 16 17 18 9 10 8 7 11')
sub('NSWorkspace.shared.open(keyURL)','Book.notice()')
sub('NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)','Optional("demo-only")')
sub('text: $draftAPIKey)', 'text: .constant(draftAPIKey)).disabled(true)')
bindings('providers',{'draftCustomName':12,'draftBaseURL':14,'draftModel':15,'modelSearchText':6})
body('fetchModels','fetchedModelsByProvider[selectedProviderID] = Book.models; isModelListExpanded = true; fetchStatus = "离线示例模型"')
body('runConnectionTest','testStatus = "演示模式，未请求接口"; Book.notice()')
save()
file('TranslationSettingsTab')
buttons('translation','0 2 1 2 7 6 3 4 5 11')
sub('NSWorkspace.shared.open(url)','Book.notice()')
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
bindings('ocr',{'viewModel.accurateMode':1,'viewModel.findQuery':3,'viewModel.replaceQuery':3})
sub('set: { viewModel.applyLayoutMode','set: { Book.hit("ocr.2"); viewModel.applyLayoutMode')
simulate('copyText')
route('openTranslate','translate');route('openTableExtractor','table');save()
file('TableResultWindow');expose('TableResultViewModel','TableResultView')
buttons('table','1 2 3')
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
sub('let historySnapshot = store.session(withID: sessionID)?.messages ?? [userMsg]','let historySnapshot = store.session(withID: sessionID)?.messages ?? [userMsg]')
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
body('saveResult','if let img = renderedCGImage { Book.output(img) }')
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
buttons('history','0 10 12 13 3 1 2 4 5 6 7 8 9')
bindings('history',{'searchText':11,'selectedIDs':14})
sub('ProjectEditor.open(item: item)','Book.open("edit", HistoryManager.shared.loadCGImage(for:item))')
sub('CollageController.shared.show(items: Array(filteredItems.filter { selectedIDs.contains($0.id) }.reversed()))','CollageController.shared.entries = filteredItems.filter { selectedIDs.contains($0.id) }.reversed().compactMap { manager.loadCGImage(for:$0) }.map(CollageController.Entry.init(image:)); Book.open("collage")')
sub('NSWorkspace.shared.activateFileViewerSelecting([HistoryManager.shared.imageURL(for: item)])','Book.notice()')
save()
file('RecentHistory');expose('RecentBrowser')
buttons('recent','0 2 2 2 1 4 5')
bindings('recent',{'controller.selection.query':3})
sub('private func handle','func handle')
sub('else { panel?.orderOut(nil) }','else { Book.back() }')
save()
file('QuickAccessOverlay');expose('QuickAccessCardView')
body('mouseDragged','Book.notice()')
save()
file('Pin/PinAnnotationWindow');expose('PinAnnotationEditorView')
sub('private func selectTool(_ tool: AnnotationTool) {','func selectTool(_ tool: AnnotationTool) { Book.tool(tool)')
for name,i in [('performUndo',10),('performRedo',11),('runOCR',14),('runQRCode',15)]:
    sub('private func '+name+'() {','func '+name+'() { Book.hit("edit.'+str(i)+'")')
sub('BarcodeService.scanAndPresent(cgImage: img)','Book.open("qr")')
for name,i in [('onBeautify',16),('onPin',17),('onSave',18)]:
    sub(name+': { [weak self] in',name+': { [weak self] in Book.hit("edit.'+str(i)+'");')
save()
file('Pin/PinWindowController')
for name,i in [('toggleTextSelectionMode',0),('translatePin',1),('openAnnotationEditor',2),('openBeautifier',3),('copyImage',4),('runOCR',5),('extractTable',6),('scanQRCode',7),('saveImage',8),('setZoomScale',9),('setOpacity',10),('rotateClockwise90',11),('flipHorizontal',12),('flipVertical',13),('toggleThumbnailMode',14),('toggleShadow',15),('toggleBorder',16),('setClickThrough',17),('closePin',18),('copySelectedOCRTextIfAny',19),('translateSelectedText',20)]:
    if i in [1,2,3,5,6,7,20]:
        target={1:'translate',2:'edit',3:'beauty',5:'ocr',6:'table',7:'qr',20:'translate'}[i]
        body(name,'Book.hit("pin.'+str(i)+'"); Book.open("'+target+'",currentCGImage)')
    else:
        s,n=re.subn('func '+name+r'\([^\n]*?\{',lambda m:m[0]+' Book.hit("pin.'+str(i)+'");',s)
        assert n==1,name
sub('self?.controller?.setTextSelectionMode(false)','Book.hit("pin.21"); self?.controller?.setTextSelectionMode(false)')
sub('        window.ignoresMouseEvents = enabled','        window.ignoresMouseEvents = false') if '        window.ignoresMouseEvents = enabled' in s else None
save()
file('Pin/PinManager')
body('pinTextCard','if let image = Self.renderTextNoteCard(text:text) { Book.pin(image) }')
save()
file('./AppDelegate')
sub('statusItem.button?.toolTip','statusItem?.button?.toolTip')
sub('let desktopHidden = DesktopIconsService.shared.areIconsHidden','let desktopHidden = Book.desktopHidden')
sub('let pinCount = PinManager.shared.activePinCount','let pinCount = Book.pinCount')
sub('if PinManager.shared.hasClickThroughPins','if Book.pinCount > 0')
save()
file('Capture/RegionRecorderController')
sub('private func showControlBar','func showControlBar')
sub('        panel.contentView = root\n        panel.orderFrontRegardless()\n        controlWindow = panel','        Book.control = root; elapsedSeconds = 0; isPaused = false; startTimer()')
sub('private var timer: Timer?', 'var timer: Timer?')
sub('        isPaused.toggle()','        Book.hit("record.0"); isPaused.toggle()')
for i,name in enumerate(['exportAsGIF','exportAsMP4','cancelRecording'],1):
    body(name,'timer?.invalidate(); Book.hit("record.'+str(i)+'"); '+('Book.back()' if i==3 else 'Book.notice()'))
save()
file('Capture/ScrollingCaptureController');expose('ScrollControlPanelState','ScrollControlHUDView')
buttons('scroll','11 6 - - 7 10 8 9')
bindings('scroll',{'state.direction':1});save()
file('Capture/CaptureSizeEditor')
for func,i in [('applyEditing',1),('cancelEditing',2)]:
    sub('func '+func+'() {','func '+func+'() { Book.hit("size.'+str(i)+'");')
save()
file('Capture/CaptureCanvasView')
sub('enableElementSnap: settings.enableElementSnapping','enableElementSnap: false')
sub('if settings.enableElementSnapping,','if false,')
for cb,i in [('onColorChanged',24),('onLineWidthChanged',25),('onFilledChanged',26),('onTextBackgroundChanged',27),('onBadgeBorderColorChanged',28)]:
    s,n=re.subn(cb+r': \{ \[weak self\] \w+ in',lambda m:m[0]+' Book.hit("capture.'+str(i)+'");',s)
    assert n==1
save()
file('Services/UpdateCheckerService')
sub('private func presentAlert','func presentAlert')
s=s[:s.index('        let response = alert.runModal()')]+'''        Book.alert = alert
    }
}
'''
save()
# Only these views can be reached through guide controls. Redirect the
# product's output callbacks to in-memory previews and local navigation.
for name in ['HistoryWindow','AIChatWindow','RecentHistory','Pin/PinAnnotationWindow','Pin/PinWindowController','Services/BarcodeService','OCRResultWindow','TranslateResultWindow']:
    file(name)
    s=s.replace('NSPasteboard.general','Book.clip')
    s=re.sub(r'PinManager.shared.pin\(cgImage: (\w+)\)',r'Book.pin(\1)',s)
    s=re.sub(r'BeautifyWindowController.shared.present\(cgImage: (\w+)\)',r'Book.open("beauty",\1)',s)
    s=re.sub(r'OCRResultWindowController.shared.present\(cgImage: (\w+), result: [^\n]*\)',r'Book.open("ocr",\1)',s)
    s=re.sub(r'^ +ToastHUD.shared.show\(L10n.t\("(Copied|Generated)[^\n]+', '        Book.notice()',s,flags=re.M)
    save()
file('Services/DelayedCaptureHUD')
sub('NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in','NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in\n            defer {}')
a=s.index('            defer {}')
b=s.index('\n        }',a)
s=s[:b]+'\n            return event'+s[b:]
save()
file('Capture/CaptureSizeEditor')
sub('func ratioChanged() {','func ratioChanged() { Book.hit("size.0");')
save()
