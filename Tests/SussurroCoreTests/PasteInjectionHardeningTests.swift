import AppKit
import Carbon.HIToolbox
import Foundation
import SussurroCore
import Testing

struct PasteInjectionHardeningTests {
    /// Builds a valid binary `UCKeyboardLayout` resource with 2 tables (table 0: unmodified, table 1: Cmd held).
    private static func makeSyntheticKeyboardLayout(baseMap: [UInt16: UniChar], cmdMap: [UInt16: UniChar]) -> Data {
        var data = Data()
        func appendUInt8(_ v: UInt8) { data.append(v) }
        func appendUInt16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        // Header sizes:
        // UCKeyboardLayout (12 bytes) + 1 UCKeyboardTypeHeader (28 bytes) = 40 bytes
        let modifiersOffset: UInt32 = 40
        // UCKeyModifiersToTableNum: 2+2+4 + 4 bytes of tableNum (entries 0..3, aligned to 4) = 12 bytes
        let charIndexOffset: UInt32 = modifiersOffset + 12
        // UCKeyToCharTableIndex: 2+2+4 + 2 * 4 = 16 bytes
        let table0Offset: UInt32 = charIndexOffset + 16
        let table1Offset: UInt32 = table0Offset + 128 * 2

        // UCKeyboardLayout
        appendUInt16(UInt16(kUCKeyLayoutHeaderFormat))
        appendUInt16(0x0100)
        appendUInt32(0) // featureInfoOffset
        appendUInt32(1) // keyboardTypeCount

        // UCKeyboardTypeHeader[0]
        appendUInt32(0) // keyboardTypeFirst
        appendUInt32(0) // keyboardTypeLast
        appendUInt32(modifiersOffset)
        appendUInt32(charIndexOffset)
        appendUInt32(0) // keyStateRecordsIndexOffset
        appendUInt32(0) // keyStateTerminatorsOffset
        appendUInt32(0) // keySequenceDataIndexOffset

        // UCKeyModifiersToTableNum (cmdKey >> 8 == 1 -> table 1)
        appendUInt16(UInt16(kUCKeyModifiersToTableNumFormat))
        appendUInt16(0) // defaultTableNum
        appendUInt32(4) // modifiersCount
        appendUInt8(0) // mod 0 -> table 0
        appendUInt8(1) // mod 1 (cmdKey >> 8) -> table 1
        appendUInt8(0)
        appendUInt8(0)

        // UCKeyToCharTableIndex
        appendUInt16(UInt16(kUCKeyToCharTableIndexFormat))
        appendUInt16(128) // keyToCharTableSize
        appendUInt32(2) // keyToCharTableCount
        appendUInt32(table0Offset)
        appendUInt32(table1Offset)

        for keyCode in UInt16(0)..<UInt16(128) {
            appendUInt16(baseMap[keyCode] ?? 0xFFFF)
        }
        for keyCode in UInt16(0)..<UInt16(128) {
            appendUInt16(cmdMap[keyCode] ?? 0xFFFF)
        }
        return data
    }

    @Test func resolvesPasteKeyCodeAcrossQWERTYDvorakAndDvorakQWERTYCommand() {
        let vChar: UniChar = 118
        let kChar: UniChar = 107

        let qwerty = Self.makeSyntheticKeyboardLayout(baseMap: [9: vChar], cmdMap: [9: vChar])
        #expect(PasteKeyCodeResolver.resolvePasteKeyCode(layoutData: qwerty, keyboardType: 0) == 9)

        // Pure Dvorak: physical key 47 produces 'v' both unmodified and with Cmd; physical key 9 produces 'k'
        let dvorak = Self.makeSyntheticKeyboardLayout(baseMap: [47: vChar, 9: kChar], cmdMap: [47: vChar, 9: kChar])
        #expect(PasteKeyCodeResolver.resolvePasteKeyCode(layoutData: dvorak, keyboardType: 0) == 47)

        // Dvorak-QWERTY Command: unmodified key 47 is 'v', but Cmd+key 9 is 'v'
        let dvorakQWERTYCmd = Self.makeSyntheticKeyboardLayout(baseMap: [47: vChar, 9: kChar], cmdMap: [9: vChar, 47: 46])
        #expect(PasteKeyCodeResolver.resolvePasteKeyCode(layoutData: dvorakQWERTYCmd, keyboardType: 0) == 9)

        // Nil or corrupt data safely falls back to kVK_ANSI_V (9)
        #expect(PasteKeyCodeResolver.resolvePasteKeyCode(layoutData: nil, keyboardType: 0) == 9)
        #expect(PasteKeyCodeResolver.resolvePasteKeyCode(layoutData: Data([0x00, 0x01]), keyboardType: 0) == 9)
    }

    @Test func deliveryTargetAssessmentDistinguishesEditableNonEditableAndCustomContainers() {
        #expect(DeliveryTargetAssessment.classify(role: "AXTextField", valueSettable: false) == .editable(role: "AXTextField"))
        #expect(DeliveryTargetAssessment.classify(role: "AXTextArea", valueSettable: true) == .editable(role: "AXTextArea"))
        #expect(DeliveryTargetAssessment.classify(role: "AXButton", valueSettable: false).isCertainlyNotEditable)
        #expect(DeliveryTargetAssessment.classify(role: "AXToolbar", valueSettable: false).isCertainlyNotEditable)
        #expect(!DeliveryTargetAssessment.classify(role: "AXGroup", valueSettable: false).isCertainlyNotEditable)
        #expect(!DeliveryTargetAssessment.classify(role: "AXWebArea", valueSettable: false).isCertainlyNotEditable)
        #expect(!DeliveryTargetAssessment.classify(role: "AXWindow", valueSettable: false).isCertainlyNotEditable)
    }

    @Test @MainActor func transientPasteboardProviderSignalsReadReceiptAndPreservesOrder() async {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        let firstType = NSPasteboard.PasteboardType("dev.mneves.test.first")
        let secondType = NSPasteboard.PasteboardType("dev.mneves.test.second")
        let originalItem = NSPasteboardItem()
        originalItem.setData(Data([1, 2, 3]), forType: firstType)
        originalItem.setString("fallback-text", forType: secondType)
        pb.clearContents()
        pb.writeObjects([originalItem])

        let snapshot = ClipboardManager.captureSnapshot(from: pb)
        #expect(snapshot.items.first?.payloads.map(\.rawType) == [firstType.rawValue, secondType.rawValue])

        let (writtenChangeCount, receipt) = ClipboardManager.writeTransientTextWithReceipt("Olá Sussurro", to: pb)
        #expect(!receipt.wasRead)

        let types = pb.pasteboardItems?.first?.types ?? []
        #expect(types.contains(ClipboardManager.transientType))
        #expect(types.contains(ClipboardManager.autoGeneratedType))

        // Resolving `.string` invokes NSPasteboardItemDataProvider and fulfills the read receipt
        let readString = pb.string(forType: .string)
        #expect(readString == "Olá Sussurro")
        let signaled = await receipt.waitForFirstRead(timeout: .milliseconds(200))
        #expect(signaled)
        #expect(receipt.wasRead)

        let restored = ClipboardManager.restore(snapshot, ifChangeCountMatches: writtenChangeCount, to: pb)
        #expect(restored)
        #expect(pb.data(forType: firstType) == Data([1, 2, 3]))
        #expect(pb.string(forType: secondType) == "fallback-text")
    }

    @Test func pasteVerifierEvaluatesConfirmedNotLandedAndUnknownCases() {
        let before = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 111)
        let afterCountChanged = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: 24, caretLocation: 24, caretLength: 0, valueHash: 222)
        let afterCaretOnly = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: 10, caretLocation: 15, caretLength: 0, valueHash: 111)
        let afterCaretOnlyOpaque = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: nil, caretLocation: 15, caretLength: 0, valueHash: nil)
        let afterUnchanged = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 111)
        let afterDifferentPID = FocusedTextSnapshot(pid: 99, role: "AXTextArea", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 111)
        let afterDifferentRole = FocusedTextSnapshot(pid: 42, role: "AXTextField", characterCount: 24, caretLocation: 24, caretLength: 0, valueHash: 222)
        let afterAllNil = FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: nil, caretLocation: nil, caretLength: nil, valueHash: nil)

        #expect(PasteVerifier.evaluate(before: before, after: afterCountChanged, userActedAfterPaste: false) == .confirmed(method: "character_count"))
        #expect(PasteVerifier.evaluate(before: before, after: afterCaretOnly, userActedAfterPaste: false) == .unknown(reason: "caret_moved_text_unchanged"))
        #expect(PasteVerifier.evaluate(before: FocusedTextSnapshot(pid: 42, role: "AXTextArea", characterCount: nil, caretLocation: 10, caretLength: 0, valueHash: nil), after: afterCaretOnlyOpaque, userActedAfterPaste: false) == .confirmed(method: "caret_moved"))
        #expect(PasteVerifier.evaluate(before: before, after: afterUnchanged, userActedAfterPaste: false) == .notLanded(reason: "unchanged_target_AXTextArea"))
        #expect(PasteVerifier.evaluate(before: before, after: afterUnchanged, userActedAfterPaste: true) == .unknown(reason: "user_acted"))
        #expect(PasteVerifier.evaluate(before: before, after: afterDifferentPID, userActedAfterPaste: false) == .unknown(reason: "focus_changed"))
        #expect(PasteVerifier.evaluate(before: before, after: afterDifferentRole, userActedAfterPaste: false) == .unknown(reason: "target_role_changed"))
        #expect(PasteVerifier.evaluate(before: before, after: afterAllNil, userActedAfterPaste: false) == .unknown(reason: "after_unreadable"))
    }

    @Test func terminalSingleLinePreparationCollapsesNewlinesCleanly() {
        let multiline = "- primeiro item\r\n- segundo item\n\n terceiro\u{2028}quarto\u{2029}quinto"
        #expect(TextInjector.preparePayloadText(multiline, singleLineForTerminal: false) == multiline)
        #expect(TextInjector.preparePayloadText(multiline, singleLineForTerminal: true) == "- primeiro item - segundo item terceiro quarto quinto")
    }
}
