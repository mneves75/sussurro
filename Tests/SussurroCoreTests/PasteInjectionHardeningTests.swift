import AppKit
import Carbon.HIToolbox
import Foundation
@testable import SussurroCore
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

    @Test func excludedBundleIdentifiersMatchTerminalsBrowsersAndElectronAppsOnly() {
        // Native apps remain eligible (Safari/Mail rely on web-area/DOM checks for embedded web views)
        for bundleID in [
            "com.apple.Notes",
            "com.apple.TextEdit",
            "com.apple.MobileSMS",
            "com.apple.dt.Xcode",
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.finder",
            nil,
        ] {
            #expect(!AccessibilityTextInserter.isExcludedBundleIdentifier(bundleID))
        }

        // Terminals, non-Safari browsers, Electron/CEF/IDEs/Office are excluded (case-insensitive)
        for excludedID in [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.mitchellh.ghostty",
            "dev.warp.Warp-Stable",
            "com.cmux.desktop",
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "company.thebrowser.Browser",
            "com.brave.Browser",
            "org.mozilla.firefox",
            "com.microsoft.edgemac",
            "com.microsoft.VSCode",
            "com.microsoft.VSCodeInsiders",
            "com.todesktop.230313mzl4w4u92",
            "com.tinyspeck.slackmacgap",
            "md.obsidian",
            "notion.id",
            "com.jetbrains.intellij",
            "com.microsoft.teams2",
        ] {
            #expect(AccessibilityTextInserter.isExcludedBundleIdentifier(excludedID))
            #expect(AccessibilityTextInserter.isExcludedBundleIdentifier(excludedID.uppercased()))
        }
    }

    @Test func classifyElementEnforcesNativeEditableAndNonWebInvariants() {
        let nativeAttrs: Set<String> = ["AXRole", "AXValue", "AXSelectedText", "AXSelectedTextRange"]

        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .eligible
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextField",
                subrole: "AXSearchField",
                enabled: nil,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .eligible
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXSecureTextField",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "secure_field")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextField",
                subrole: kAXSecureTextFieldSubrole as String,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "secure_field")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: false,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "disabled_element")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs.union(["AXDOMIdentifier"]),
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "web_dom_element")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: true
            ) == .ineligible(reason: "web_area_ancestor")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: false,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "selected_text_not_settable")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXTextArea",
                subrole: nil,
                enabled: true,
                attributeNames: ["AXRole", "AXValue"],
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "selected_text_not_settable")
        )
        #expect(
            AccessibilityTextInserter.classifyElement(
                role: "AXGroup",
                subrole: nil,
                enabled: true,
                attributeNames: nativeAttrs,
                selectedTextSettable: true,
                hasWebAreaAncestor: false
            ) == .ineligible(reason: "role_AXGroup")
        )
    }

    @Test func directAXBaselineVerificationAndSelectionCollapseWorkCorrectly() {
        let opaque = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: nil, caretLocation: nil, caretLength: nil, valueHash: nil)
        let before = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 100)
        #expect(!AccessibilityTextInserter.hasVerifiableBaseline(opaque))
        #expect(AccessibilityTextInserter.hasVerifiableBaseline(before))

        // Character count delta
        let afterCount = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: 22, caretLocation: 22, caretLength: 0, valueHash: 200)
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: afterCount, payloadUTF16Length: 12) == .confirmed(method: "ax_character_count"))

        // Value hash delta when character count is nil
        let beforeHashOnly = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: nil, caretLocation: 0, caretLength: 0, valueHash: 100)
        let afterHashOnly = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: nil, caretLocation: 5, caretLength: 0, valueHash: 200)
        #expect(AccessibilityTextInserter.verifyInsertion(before: beforeHashOnly, after: afterHashOnly, payloadUTF16Length: 5) == .confirmed(method: "ax_value_changed"))

        // Exact same-length selection replacement (count and hash unchanged, selection collapsed at end)
        let beforeSelected = FocusedTextSnapshot(pid: 10, role: "AXTextField", characterCount: 5, caretLocation: 2, caretLength: 5, valueHash: 555)
        let afterReplaced = FocusedTextSnapshot(pid: 10, role: "AXTextField", characterCount: 5, caretLocation: 7, caretLength: 0, valueHash: 555)
        #expect(AccessibilityTextInserter.verifyInsertion(before: beforeSelected, after: afterReplaced, payloadUTF16Length: 5) == .confirmed(method: "ax_selection_replaced"))

        // Opaque caret advance
        let beforeCaret = FocusedTextSnapshot(pid: 10, role: "AXTextField", characterCount: nil, caretLocation: 4, caretLength: 0, valueHash: nil)
        let afterCaret = FocusedTextSnapshot(pid: 10, role: "AXTextField", characterCount: nil, caretLocation: 9, caretLength: 0, valueHash: nil)
        #expect(AccessibilityTextInserter.verifyInsertion(before: beforeCaret, after: afterCaret, payloadUTF16Length: 5) == .confirmed(method: "ax_caret_moved"))

        // Silent drop when count/hash/caret remain identical
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: before, payloadUTF16Length: 5) == .silentDrop(reason: "unchanged_target_AXTextArea"))

        // Unverifiable post-write states do NOT classify as silentDrop
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: opaque, payloadUTF16Length: 5) == .unverifiableAfterWrite(reason: "after_unreadable"))
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: nil, payloadUTF16Length: 5) == .unverifiableAfterWrite(reason: "after_unreadable"))
        let diffPID = FocusedTextSnapshot(pid: 99, role: "AXTextArea", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 100)
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: diffPID, payloadUTF16Length: 5) == .unverifiableAfterWrite(reason: "focus_changed"))
        let diffRole = FocusedTextSnapshot(pid: 10, role: "AXTextField", characterCount: 10, caretLocation: 10, caretLength: 0, valueHash: 100)
        #expect(AccessibilityTextInserter.verifyInsertion(before: before, after: diffRole, payloadUTF16Length: 5) == .unverifiableAfterWrite(reason: "role_changed"))

        // Selection collapse detection when target keeps inserted text selected
        let afterStillSelected = FocusedTextSnapshot(pid: 10, role: "AXTextArea", characterCount: 15, caretLocation: 10, caretLength: 5, valueHash: 300)
        #expect(AccessibilityTextInserter.shouldCollapseSelectionToEnd(before: before, after: afterStillSelected, payloadUTF16Length: 5))
        #expect(!AccessibilityTextInserter.shouldCollapseSelectionToEnd(before: before, after: afterCount, payloadUTF16Length: 12))
    }

    @Test @MainActor func textInjectorDirectAXWritesZeroClipboardAndZeroCommandV() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        pb.clearContents()
        pb.setString("preserve-me-secret", forType: .string)
        let initialChangeCount = pb.changeCount

        var pasteEvents = 0
        var directCalls = 0
        var verdicts: [PasteVerificationVerdict] = []

        let outcome = TextInjector.inject(
            "The coffee is ready.",
            autoPaste: true,
            restoreDelayMs: 250,
            expectedAppPID: 123,
            terminalSingleLinePaste: false,
            directAXInsertion: true,
            pasteboard: pb,
            onVerification: { verdicts.append($0) },
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            frontmostPIDProvider: { 123 },
            assessTarget: { _ in .editable(role: "AXTextArea") },
            directInserter: { _, _ in
                directCalls += 1
                return .inserted(verificationMethod: "ax_character_count")
            },
            postPasteEvent: { _ in
                pasteEvents += 1
                return true
            }
        )

        #expect(outcome == .insertedDirectly)
        #expect(directCalls == 1)
        #expect(pasteEvents == 0)
        #expect(pb.changeCount == initialChangeCount)
        #expect(pb.string(forType: .string) == "preserve-me-secret")
        #expect(verdicts == [.confirmed(method: "ax_character_count")])

        // Oversized (>25 MB) clipboard item must not block zero-clipboard direct insertion
        pb.clearContents()
        pb.setData(Data(count: 26 * 1024 * 1024), forType: NSPasteboard.PasteboardType("dev.mneves.test.large"))
        let bigChangeCount = pb.changeCount

        let bigOutcome = TextInjector.inject(
            "Still inserts without touching clipboard.",
            autoPaste: true,
            restoreDelayMs: 250,
            expectedAppPID: 123,
            terminalSingleLinePaste: false,
            directAXInsertion: true,
            pasteboard: pb,
            onVerification: nil,
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            frontmostPIDProvider: { 123 },
            assessTarget: { _ in .editable(role: "AXTextArea") },
            directInserter: { _, _ in .inserted(verificationMethod: "ax_value_changed") },
            postPasteEvent: { _ in
                pasteEvents += 1
                return true
            }
        )

        #expect(bigOutcome == .insertedDirectly)
        #expect(pasteEvents == 0)
        #expect(pb.changeCount == bigChangeCount)
    }

    @Test @MainActor func textInjectorFallsBackOnDropOrIneligibleAndGuardsDoublePaste() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        for fallbackResult in [
            DirectAXInsertionResult.silentDrop(reason: "unchanged_target_AXTextArea"),
            DirectAXInsertionResult.ineligible(reason: "web_area_ancestor"),
            DirectAXInsertionResult.failed(reason: "ax_set_selected_text_-25204"),
        ] {
            pb.clearContents()
            pb.setString("before-\(fallbackResult)", forType: .string)
            let beforeCount = pb.changeCount
            var pasteEvents = 0

            let outcome = TextInjector.inject(
                "Fallback payload",
                autoPaste: true,
                restoreDelayMs: 120,
                expectedAppPID: 123,
                terminalSingleLinePaste: false,
                directAXInsertion: true,
                pasteboard: pb,
                onVerification: nil,
                isAccessibilityTrusted: { true },
                isSecureInputActive: { false },
                frontmostPIDProvider: { 123 },
                assessTarget: { _ in .editable(role: "AXTextArea") },
                directInserter: { _, _ in fallbackResult },
                postPasteEvent: { _ in
                    pasteEvents += 1
                    return true
                }
            )

            #expect(outcome == .pasted)
            #expect(pasteEvents == 1)
            #expect(pb.changeCount == beforeCount + 1)
            #expect(pb.string(forType: .string) == "Fallback payload")
        }

        // Disabled directAXInsertion or terminalSingleLinePaste skips directInserter completely
        for (directEnabled, singleLine) in [(false, false), (true, true)] {
            pb.clearContents()
            pb.setString("original", forType: .string)
            var directCalls = 0
            var pasteEvents = 0

            let outcome = TextInjector.inject(
                "line 1\nline 2",
                autoPaste: true,
                restoreDelayMs: 120,
                expectedAppPID: 123,
                terminalSingleLinePaste: singleLine,
                directAXInsertion: directEnabled,
                pasteboard: pb,
                onVerification: nil,
                isAccessibilityTrusted: { true },
                isSecureInputActive: { false },
                frontmostPIDProvider: { 123 },
                assessTarget: { _ in .editable(role: "AXTextArea") },
                directInserter: { _, _ in
                    directCalls += 1
                    return .inserted(verificationMethod: "ax_character_count")
                },
                postPasteEvent: { _ in
                    pasteEvents += 1
                    return true
                }
            )

            #expect(outcome == .pasted)
            #expect(directCalls == 0)
            #expect(pasteEvents == 1)
        }

        // Unverifiable after write must NOT fall back to clipboard paste (prevents double-paste)
        pb.clearContents()
        pb.setString("keep-intact", forType: .string)
        let unchangedCount = pb.changeCount
        var pasteEvents = 0
        var verdicts: [PasteVerificationVerdict] = []

        let ambiguousOutcome = TextInjector.inject(
            "Ambiguous post-write",
            autoPaste: true,
            restoreDelayMs: 120,
            expectedAppPID: 123,
            terminalSingleLinePaste: false,
            directAXInsertion: true,
            pasteboard: pb,
            onVerification: { verdicts.append($0) },
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            frontmostPIDProvider: { 123 },
            assessTarget: { _ in .editable(role: "AXTextArea") },
            directInserter: { _, _ in .unverifiableAfterWrite(reason: "after_unreadable") },
            postPasteEvent: { _ in
                pasteEvents += 1
                return true
            }
        )

        #expect(ambiguousOutcome == .insertedDirectly)
        #expect(pasteEvents == 0)
        #expect(pb.changeCount == unchangedCount)
        #expect(verdicts == [.unknown(reason: "after_unreadable")])
    }

    @Test func appSettingsDirectAXInsertionBackwardCompatibilityAndOutcomeBadge() throws {
        let emptyJSON = Data("{}".utf8)
        let decodedDefault = try JSONDecoder().decode(AppSettings.self, from: emptyJSON)
        #expect(decodedDefault.directAXInsertionEnabled)

        let disabledJSON = Data(#"{"directAXInsertionEnabled":false}"#.utf8)
        let decodedDisabled = try JSONDecoder().decode(AppSettings.self, from: disabledJSON)
        #expect(!decodedDisabled.directAXInsertionEnabled)

        #expect(PasteOutcome.insertedDirectly.badgeText == "Inserted")
    }

    @Test func caretAnchorLocatorConvertsCoordinatesAndComputesPlacement() {
        // Primary display (1080pt tall)
        let primaryCaret = CGRect(x: 320, y: 200, width: 2, height: 18)
        let primaryAppKit = CaretAnchorLocator.axRectToAppKitRect(primaryCaret, primaryScreenHeight: 1080)
        #expect(primaryAppKit == CGRect(x: 320, y: 862, width: 2, height: 18))

        // Secondary display positioned above primary (negative AX y)
        let abovePrimaryCaret = CGRect(x: 150, y: -300, width: 2, height: 18)
        let aboveAppKit = CaretAnchorLocator.axRectToAppKitRect(abovePrimaryCaret, primaryScreenHeight: 1080)
        #expect(aboveAppKit == CGRect(x: 150, y: 1362, width: 2, height: 18))

        // Secondary display positioned below primary (AX y > primary height)
        let belowPrimaryCaret = CGRect(x: 150, y: 1200, width: 2, height: 18)
        let belowAppKit = CaretAnchorLocator.axRectToAppKitRect(belowPrimaryCaret, primaryScreenHeight: 1080)
        #expect(belowAppKit == CGRect(x: 150, y: -138, width: 2, height: 18))

        // Usable AX rect validation
        #expect(CaretAnchorLocator.isUsableCaretAXRect(CGRect(x: 100, y: 100, width: 2, height: 18)))
        #expect(CaretAnchorLocator.isUsableCaretAXRect(CGRect(x: 100, y: 100, width: 0, height: 18)))
        #expect(!CaretAnchorLocator.isUsableCaretAXRect(.zero))
        #expect(!CaretAnchorLocator.isUsableCaretAXRect(CGRect(x: 100, y: 100, width: 10, height: 0)))
        #expect(!CaretAnchorLocator.isUsableCaretAXRect(CGRect(x: 100, y: 100, width: 500, height: 20)))
        #expect(!CaretAnchorLocator.isUsableCaretAXRect(CGRect(x: CGFloat.nan, y: 100, width: 2, height: 18)))

        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let panelSize = CGSize(width: 260, height: 74)

        // Normal placement above caret, leading-offset left of caret
        let normalAnchor = CGRect(x: 420, y: 600, width: 2, height: 18)
        let normal = CaretAnchorLocator.computePanelPlacement(
            panelSize: panelSize,
            anchorRect: normalAnchor,
            visibleFrame: visibleFrame,
            horizontalLeadingInset: 36,
            verticalGap: 8,
            edgeMargin: 10
        )
        #expect(!normal.placedBelowAnchor)
        #expect(normal.origin == CGPoint(x: 384, y: 626))

        // Flip below caret when near top edge of visibleFrame
        let topEdgeAnchor = CGRect(x: 420, y: 840, width: 2, height: 18)
        let flipped = CaretAnchorLocator.computePanelPlacement(
            panelSize: panelSize,
            anchorRect: topEdgeAnchor,
            visibleFrame: visibleFrame,
            horizontalLeadingInset: 36,
            verticalGap: 8,
            edgeMargin: 10
        )
        #expect(flipped.placedBelowAnchor)
        #expect(flipped.origin == CGPoint(x: 384, y: 758))

        // Clamp horizontally at left and right screen edges
        let leftCaret = CGRect(x: 12, y: 400, width: 2, height: 18)
        let leftClamped = CaretAnchorLocator.computePanelPlacement(
            panelSize: panelSize,
            anchorRect: leftCaret,
            visibleFrame: visibleFrame,
            horizontalLeadingInset: 36,
            verticalGap: 8,
            edgeMargin: 10
        )
        #expect(leftClamped.origin.x == 10)

        let rightCaret = CGRect(x: 1400, y: 400, width: 2, height: 18)
        let rightClamped = CaretAnchorLocator.computePanelPlacement(
            panelSize: panelSize,
            anchorRect: rightCaret,
            visibleFrame: visibleFrame,
            horizontalLeadingInset: 36,
            verticalGap: 8,
            edgeMargin: 10
        )
        #expect(rightClamped.origin.x == 1170)
    }

    @Test func defaultSettingsUseNearCursorHUDAndLivePreview() throws {
        let defaults = AppSettings()
        #expect(defaults.hudPosition == .nearCursor)
        #expect(defaults.livePreviewEnabled)
        #expect(HUDPosition.nearCursor.displayName == "Near Text Cursor")

        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(decoded.hudPosition == .nearCursor)
        #expect(decoded.livePreviewEnabled)
    }
}
