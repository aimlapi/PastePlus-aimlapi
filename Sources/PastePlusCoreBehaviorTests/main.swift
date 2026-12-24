import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PastePlusAgentWire
import PastePlusCore
import SQLite3
import UniformTypeIdentifiers

@main
struct PastePlusCoreBehaviorTests {
    @MainActor
    static func main() async throws {
        AppLocalization.setPreference(.zhHans)
        if CommandLine.arguments.contains("--clipboard-source-data") {
            try clipboardSourceDataRoundTripsWithoutFlattening()
            try clipboardSourceDataCountsTowardBudgetsAndCleanup()
            try clipboardSourceDataReferencesPreviewAndIgnoresCommodityFormats()
            try clipboardLegacyAdobeFormatsRoundTripForSmallArtwork()
            try clipboardEphemeralAndPromiseTypesAreExcludedFromSnapshots()
            try clipboardPDFArtworkPreviewAndDetection()
            try clipboardFirstNonEmptyDataReadsOnceWithoutForceUnwrap()
            clotheslineDropQuartzYConversion()
            print("Clipboard source data checks passed")
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--write-sync-vectors"), CommandLine.arguments.count > index + 2 {
            try SyncVectors.write(noisePath: CommandLine.arguments[index + 1], to: CommandLine.arguments[index + 2])
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--sync-interop"), CommandLine.arguments.count > index + 1 {
            try await SyncInteropTests.runAll(program: CommandLine.arguments[index + 1])
            return
        }
        if CommandLine.arguments.contains("--sync-discovery") { return try await SyncEngineTests.devicesFindEachOtherOnTheLocalNetwork() }
        try await SyncBehaviorTests.runAll()
        if CommandLine.arguments.contains("--sync") { return }
        try urlTextIsClassifiedAsLink()
        try plainTextIsClassifiedAsText()
        try filePathsAreStoredAsFileRecords()
        try sqliteFileRecordsRoundTripAndFilterByKind()
        try duplicateClipboardContentIsIgnored()
        try clipboardHistoryBudgetUpsertsAndBounds()
        try emptyClipboardPayloadsAreRejected()
        try oversizedClipboardTextIsRejected()
        try invalidClipboardImageIsRejected()
        try clipboardSourceDataRoundTripsWithoutFlattening()
        try clipboardSourceDataCountsTowardBudgetsAndCleanup()
        try clipboardSourceDataReferencesPreviewAndIgnoresCommodityFormats()
        try clipboardLegacyAdobeFormatsRoundTripForSmallArtwork()
        try clipboardEphemeralAndPromiseTypesAreExcludedFromSnapshots()
        try clipboardPDFArtworkPreviewAndDetection()
        try clipboardFirstNonEmptyDataReadsOnceWithoutForceUnwrap()
        clotheslineDropQuartzYConversion()
        try persistenceStoreRecoversFromBackup()
        try sqliteStoreMigratesAndPagesWithoutDataLoss()
        try sqliteSearchKeepsSubsequenceSemanticsAndRejectsStaleCleanup()
        try historySearchRanksMatchesBeforeRecencyAndPages()
        try historySearchAppendsSourceApplicationMatchesAfterContent()
        try historyLimitsValidateAndExposeRisk()
        try historyBudgetInputValidationIsStrict()
        try sqliteIncrementalCRUDAndMigrationRollback()
        try sqliteUpdateLastUsedPromotesRecordToFront()
        try sqliteUpdateLastUsedPreservesOrderWhenRequested()
        try menuBarIconSettingDefaultsAndPersists()
        try historyPanelItemsMergeGroupsIntoTimeline()
        try historyPanelItemsListTodosQRCodesAndExpandedMembers()
        historyPanelItemsHoldPlacesForUnfinishedContent()
        try sqliteDuplicatesKeepKnownSourceAndLatestTime()
        try clipboardGroupPaletteRotatesAndNamesGroups()
        try sqliteGroupsStoreMembersAndCascade()
        try sqliteGroupedRecordsAreProtectedFromCleanup()
        try sqliteCollectingUpsertAddsToGroupAndKeepsDuplicates()
        try themeSurfaceSolidityIsPerThemeAndPersists()
        try twoLayerThemeStyleAndPalettePersistenceAndMigration()
        try nativeLiquidGlassPreferencePersistsAndFollowsOpacityPolicy()
        try clotheslineRailSoftnessDefaultsAndPersistence()
        try panelBackdropSettingsDefaultAndPersistenceRoundTrip()
        panelBackdropCropRectAndScrimCalculations()
        try sqliteLargeHistoryOpensWithBoundedPage()
        try sqliteImageBudgetDeletesCommittedOrphanImmediately()
        try favoritesMigratePersistAndKeepStablePaging()
        try favoritesSurviveCleanupAndProtectSharedImages()
        try clearHistoryKeepsFavoritesAndTheirImages()
        try favoriteHotKeysDefaultPersistAndResolveConflicts()
        try quickActionsMigrateAndPersist()
        try quickActionsQueryCompleteHistoryBySource()
        try quickActionDownloadsPreserveContentAndAvoidOverwrites()
        try exportDirectoryPathRoundTripAndLegacyDecode()
        try exportDirectoryResolutionAndFallback()
        try directSaveDirectoryResolutionRequiresConfiguredWritablePath()
        try markdownExportDirectoryPathRoundTripAndLegacyDecode()
        try sqliteFetchAllGroupMembersReturnsMoreThan200InPanelOrder()
        try collectionMarkdownExportProducesFolderWithOrderAndImages()
        try sqliteUpsertCanonicalIDOnDedupAndFetchById()
        boundedWorkGateNeverExceedsCapacity()
        try retentionCleanupDeletesExpiredRecordsAndImageFiles()
        try todoConversionPreservesMetadata()
        try todoConversionUsesEditedTitle()
        todoTitleRenameTrimsInputAndRejectsEmptyTitle()
        standaloneTodoDefaultsAreNormalized()
        todoFiltersAndSortsByCompletionAndDueDate()
        todoDueStateDistinguishesOverdueAndToday()
        try qrCodeDefaultContentUsesTextAndLinksOnly()
        try qrCodeFileStoreWritesPNGAndMetadata()
        try persistentDatabaseDefaultsMissingQRCodes()
        try persistentClipboardRecordDefaultsMissingSourceApplication()
        supportPathMigrationRewritesLegacyAbsoluteImagePaths()
        screenRecordSettingsClampAndDecodeDefaults()
        screenRecordAutoZoomSettingsDecodeDefaults()
        screenRecordAutoZoomSensitivityChangesShotSplitting()
        screenRecordAutoZoomSkipsSmallSelectionsAndEmptyTelemetry()
        screenRecordAutoZoomClustersClicksByTimeAndSpace()
        screenRecordAutoZoomHandlesDragTypingAndScroll()
        screenRecordAutoZoomCameraTrackStaysInBoundsWithoutOvershoot()
        screenRecordTelemetryRetimesToFirstVideoFrame()
        screenRecordAutoZoomCameraEasesAndLandsOnTime()
        screenCaptureGeometryMapsSelectionLocalAndSourceRect()
        screenRecordClickPulseAndKeyHUDLogic()
        menuBarPresentationUsesVisibleIcon()
        menuBarDropdownTabsMatchUnifiedHistoryTabs()
        menuBarDropdownAnchorCentersBelowStatusItem()
        menuBarDropdownAnchorClampsToScreenEdges()
        cursorPanelAnchorFlipsToFitAroundPointer()
        historyDeleteConfirmationDefaultsToCurrentTab()
        historyDeleteConfirmationScopesFavoritesAndAll()
        menuBarDropdownTabsCycleWithTab()
        panelPresentationUsesDrawersAndAutoHide()
        settingsChangePolicyReportsOnlyAffectedCapabilities()
        themeSettingDefaultsAndMigratesLegacyAppearance()
        launchAtLoginStatusProvidesSwitchSemantics()
        pinnedPanelDisablesAutoHide()
        childInteractionsSuspendAutoHide()
        resignKeyInsidePanelDoesNotAutoHide()
        fuzzySearchMatchesSubsequence()
        panelPresentationIsCompact()
        clotheslinePresentationFitsHangingCards()
        try historyPanelStyleDefaultsToCardsAndSurvivesLegacyPayload()
        try panelPlacementDefaultsAndSurvivesLegacyPayload()
        panelPresentationFramesFollowConfiguredEdge()
        historyFilterMapsToQueryRules()
        clotheslineDropPolicyDecidesOutcome()
        deviceBarFitsItsPanel()
        deviceBarFindsTheDeviceUnderThePointer()
        clotheslineDragSessionTrackerValidatesActiveSession()
        clotheslineDoubleClickIgnoresMissingClickCount()
        clotheslineRodAnchorsAlignWithCells()
        historyPanelBodyHeightStaysWithinDrawer()
        historyEmptyCardFitsWithinRailWithBorderClearance()
        clotheslineEmptyCardFitsWithinRailAtMaxSoftness()
        historyQRCodeComposerIsSingleLineAndPreviewless()
        qrCodeGridUsesCompactScannableCards()
        drawerScreenSelectionPrefersWorkingWindowScreen()
        drawerScreenSelectionUsesLargestWindowIntersection()
        drawerScreenSelectionFallsBackToMouseScreen()
        drawerSlideFallsBackToFadeWhenHiddenFrameCrossesAnotherScreen()
        drawerSlideFallsBackToFadeForAdjacentScreens()
        drawerSlideSupportsClearEdgesInEveryDirection()
        defaultHotKeysPreserveExistingModifierEncoding()
        historyItemHotKeysDefaultAndPersist()
        hotKeyComparisonUsesNormalizedModifiers()
        functionKeysWorkWithoutModifiers()
        allConfiguredHotKeysRejectEveryPairwiseConflict()
        historyItemHotKeysYieldToScreenshotOnLoadCollision()
        hotKeyAssignmentKeepsCurrentAndClearsConflict()
        hotKeyAssignmentRejectsStealingScreenshot()
        unsetHotKeysAreDistinctAndDoNotMatch()
        collageHotKeyDefaultsAndDecodesWhenMissing()
        screenshotHotKeyAndStyleDefaultsAndDecodesWhenMissing()
        screenshotPanelActionHotKeysDefaultsMigrationAndPolicies()
        try screenshotDirectModeAndTranslateHotKeysDefaultsPersistenceAndConflicts()
        screenshotRegionMemoryAndPickedColorFormatting()
        pickedColorSamplingConvertsToSRGBAndIgnoresDimOverlay()
        screenshotSelectionAndSnapPolicies()
        screenshotUIElementPolicyPicksControlsNotText()
        screenshotUIElementDescentStaysInsideBudgets()
        screenshotUIElementDescentEmitsPostOrderAndDescendsRowsAndCells()
        screenshotAXWakePolicyLeavesExistingAssistiveStateAlone()
        screenshotAXHostProcessResolvesElectronHelperBundles()
        screenshotAXHostProcessScopesWakeToLazyWebApps()
        screenshotSpatialIndexEnforcesZOrderLeafStabilityContainersAndCap()
        screenshotExportLayoutAddsShadowPadding()
        screenshotExportPixelLayoutAlignsFractionalPaddingSymmetrically()
        screenshotShadowFollowsContentPadding()
        screenshotArrowGeometryProducesHead()
        screenshotToolSizesAreRememberedPerDisplay()
        screenshotCurvedArrowBulgesConsistentlyAndHitTestsArc()
        screenshotRecolorTargetsSelectedThenLatestAnnotation()
        screenshotAnnotationColorSupportsCustomColorsAndRemembersChoice()
        screenshotLineStylesPersistAndShiftSnapsToAxis()
        screenshotRectangleCornerRadiusPersistsAndScales()
        screenshotPenStrokesPersistMoveAndHitTest()
        screenshotPenGeometrySmoothsAndWaves()
        screenshotStrokeWidthIsFixedScreenPoints()
        screenshotAnnotationMoveAndHitTest()
        try screenshotElementSnapDelayCodecAndClamp()
        screenshotHoverPolicyResolveAndCornerRadius()
        screenshotSnapMorphSpringContinuityAndReduceMotion()
        screenshotSnapHierarchyBuildDedupAndStep()
        screenshotSnapScrollAccumulatorDetentsAndTrackpad()
        scrollingCaptureStitchAlignsKnownScrollDelta()
        collageTemplateCatalogCoversCommonLayouts()
        collageCatalogKeepsLayoutAcrossAspectRatios()
        collageAutoFillSwapAndFitZoom()
        collageStylePresetsKeepBackgroundImage()
        collageExportSizeUses1080HeightBase()
        collageFillPolicyFillsEmptyThenReplaces()
        collageTemplateChangeKeepsPrefixAssignments()
        collagePlacementMathCoversAndPans()
        collageTemplateOrderingPinsFavoritesFirst()
        collageFavoriteToggleInsertsAtFront()
        collageStyleLayoutAppliesPaddingAndSpacing()
        collageStylePreferencesDecodeWhenMissing()
        duplicatePanelShowIsSuppressed()
        shortcutToggleHidesVisiblePanelAndShowsHiddenPanel()
        clipboardCardsUseUniformMetrics()
        accessibilityPromptIsOnlyShownOnce()
        diagnosticLogFormatsOneLineWithLevelAndCategory()
        diagnosticLogRotatesOnlyWhenCurrentFileWouldExceedLimit()
        diagnosticExportDocumentJoinsHeaderThenOlderThenCurrentLogs()
        diagnosticSessionMarkerReportsOnlyPreviousUncleanExit()
        crashReportScanMatchesOwnReportsSinceWatermark()
        crashReportSummaryKeepsExceptionStackAndImages()
        jetsamSummaryReportsOnlyKilledOwnProcess()
        diagnosticExportAppendsCrashReportsSection()
        feedbackMailTemplateRoundTripsThroughMailto()
        persistenceLoadStateDiagnosticUsesCaseNamesOnly()
        try appLanguageResolutionAndPersistence()
        localizedCoreStringsFollowResolvedLanguage()
        try soundFeedbackSettingsDefaultsCodableAndPersistence()
        soundFeedbackFallbackResolutionCooldownAndChangeDetection()
        try syncSettingsPersistence()
        try historyTabSettingsNormalizeReorderAndNavigate()
        try historyTabSettingsPersistenceAndTodoShortcutRouting()
        try combinedSoundFeedbackAndHistoryTabsPersistence()
        try imageExportFormatDecodingAndPersistence()
        try nativeImageExportEncoderAndRecordExport()
        try settingsGuidanceReconciliationAutoDismissAndPersistence()
        try screenshotM1LegacyCompatibilityAndQuickPresets()
        try screenshotM2StepStampEllipseHighlighterAndEraser()
        hdrToneMapperPreservesSdrBandCompressesHighlightsAndHandlesEdgeCases()
        hdrToneMapperOptimizedPathsMatchReferenceBitExact()
        hdrHighlightGateKeepsSdrFramesAwayFromToneMapping()
        screenshotCaptureFlightStateCoalescesInFlightAndSupportsCancel()
        multiDisplayGeometryPlansSingleAndCrossDisplaySlicesAndClampsPins()
        try pinPersistenceModelsRoundTripCorruptFallbackAndClosedPruning()
        try m3m4ConfigCompatibilityAndUnboundClickThroughHotKey()
        testUpdateChannelPolicy()
        pickedColorSamplingHandles24BitRGBAndOutOfBoundsLoupe()
        try occludedWindowSettingAndSpatialIndexZOrderOcclusion()
        screenRecordConcurrencyAllowsScreenshotAndExcludesRecordChrome()
        try wave1SqliteOcrIndexAndSettingsRoundTrip()
        wave1TextTransformsAndPasteQueue()
        try ocrColumnsKeepSchemaVersionReadableByOlderBuilds()
        try plainTextPasteAndStripFormatting()
        try openSettingsShortcutDefaultsPersistsAndResolvesConflicts()
        try await wave2AgentEcosystemAndWireProtocol()
        try wave3BackdropPrivacyStructuredOcrAndTranslation()
        wave4LongImagePagePlanner()
        try wave2To4AuditRegressions()
        localAgentProtocolAndParsers()
        try screenshotFramingModelsLayoutAndPlacement()
        try clipboardImageFilePolicyAndSqliteImageFilter()
        modelEndpointPresetsAndParameterCompatibility()
        localAgentTimingFormattingAndStreamPhase()
        ocrTextBoxHelperWireAndDispatch()
        liveTextLinesKeepVisualRowsAndPositions()
        liveTextLinesRejectIncompleteLayout()
        liveTextLinesFollowSystemTranscript()
        liveTextTilesCoverOversizedImages()
        localAgentTimingRecognitionPhase()
        stableSortedMatchesStandardSort()
        #if PASTEPLUS_DEBUG_TOOLS
        launchOptionsParsingAndSafetyGuards()
        debugDataDirectoryPolicyProtectsProductionData()
        try controlPlaneProtocolRoundTrips()
        secretRedactorMasksSensitiveTokensOnly()
        secretRedactorSearchPreviewDoesNotLeakSecrets()
        #endif
        print("PastePlusCoreBehaviorTests passed")
    }

    /// 多项目、多格式和延迟提供的 Illustrator 数据逐字节保留，位图仅作预览。
    @MainActor
    private static func clipboardSourceDataRoundTripsWithoutFlattening() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let png = try QRCodeImageGenerator.pngData(for: "editable artwork")
        let nativeType = NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")
        let nativeData = Data([0, 255, 65, 73, 0, 1, 2, 3])
        let first = NSPasteboardItem()
        first.setData(nativeData, forType: nativeType)
        first.setData(Data("%PDF-artwork".utf8), forType: .pdf)
        first.setData(png, forType: .png)
        let second = NSPasteboardItem()
        second.setString("second artwork", forType: .string)
        let provider = ClipboardSourceDataProvider()
        let svgType = NSPasteboard.PasteboardType("com.adobe.illustrator.svg")
        second.setDataProvider(provider, forTypes: [svgType])
        expectTrue(pasteboard.writeObjects([first, second]))
        let snapshot = try ClipboardPasteboardSnapshot.capture(from: pasteboard, maximumBytes: 1_000_000)
        expectEqual(try ClipboardPasteboardSnapshot.capture(from: pasteboard, maximumBytes: 1_000_000), snapshot)
        let expectedTypes = pasteboard.pasteboardItems!.map(\.types)
        let expectedData = pasteboard.pasteboardItems!.map { item in
            item.types.map { item.data(forType: $0) }
        }
        let changeCount = pasteboard.changeCount
        let restoredItems = try ClipboardPasteboardSnapshot.restoredItems(snapshot)
        expectEqual(pasteboard.changeCount, changeCount)
        expectEqual(restoredItems.map(\.types), expectedTypes)
        expectEqual(restoredItems.map { item in
            item.types.map { item.data(forType: $0) }
        }, expectedData)

        pasteboard.clearContents()
        pasteboard.setString("another copy", forType: .string)
        expectTrue(try ClipboardPasteboardSnapshot.restore(snapshot, to: pasteboard))
        expectEqual(pasteboard.pasteboardItems!.map(\.types), expectedTypes)
        expectEqual(pasteboard.pasteboardItems!.map { item in
            item.types.map { item.data(forType: $0) }
        }, expectedData)
        expectEqual(pasteboard.pasteboardItems?.first?.data(forType: nativeType), nativeData)
        expectEqual(pasteboard.pasteboardItems?.last?.data(forType: svgType), provider.data)

        let editable = try ClipboardRecordFactory.record(
            from: .image(data: png, fileExtension: "png", pasteboardData: snapshot)
        )
        let flattened = try ClipboardRecordFactory.record(from: .image(data: png, fileExtension: "png"))
        expectFalse(editable.contentHash == flattened.contentHash)
        expectTrue(editable.contentHash.hasSuffix(".source.png"), "源数据丢失时必须能阻止降级粘贴")
        let changed = NSPasteboardItem()
        changed.setData(Data("different layers".utf8), forType: nativeType)
        changed.setData(png, forType: .png)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([changed]))
        let changedSnapshot = try ClipboardPasteboardSnapshot.capture(from: pasteboard, maximumBytes: 1_000_000)
        let changedRecord = try ClipboardRecordFactory.record(
            from: .image(data: png, fileExtension: "png", pasteboardData: changedSnapshot)
        )
        expectFalse(editable.contentHash == changedRecord.contentHash, "相同预览不能覆盖不同源数据")

        do {
            _ = try ClipboardPasteboardSnapshot.capture(from: pasteboard, maximumBytes: 1)
            fatalError("超过预算的源数据不应被截断保存")
        } catch ClipboardRecordFactoryError.imageTooLarge { }
        do {
            _ = try ClipboardPasteboardSnapshot.restore(Data("invalid".utf8), to: pasteboard)
            fatalError("损坏的源数据不应覆盖剪贴板")
        } catch { }
        expectEqual(pasteboard.data(forType: nativeType), Data("different layers".utf8))
    }

    /// 与预览相同的位图只记引用；只有通用格式时不保存源数据；原生格式读不出时拒绝残缺快照。
    @MainActor
    private static func clipboardSourceDataReferencesPreviewAndIgnoresCommodityFormats() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let png = try QRCodeImageGenerator.pngData(for: "preview referenced once")
        let otherPNG = try QRCodeImageGenerator.pngData(for: "another preview")
        let nativeType = NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")
        let nativeData = Data("layered artwork".utf8)

        let web = NSPasteboardItem()
        web.setData(png, forType: .png)
        web.setString("<img src=\"a.png\">", forType: .html)
        web.setString("https://example.com/a.png", forType: NSPasteboard.PasteboardType("public.url"))
        web.setString("com.example.browser", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        expectTrue(pasteboard.writeObjects([web]))
        expectFalse(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard), "网页图片只有通用格式，不应保存源数据")

        pasteboard.clearContents()
        let firstPNG = NSPasteboardItem()
        firstPNG.setData(png, forType: .png)
        let secondPNG = NSPasteboardItem()
        secondPNG.setData(otherPNG, forType: .png)
        expectTrue(pasteboard.writeObjects([firstPNG, secondPNG]))
        expectTrue(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard), "多个项目只存预览会丢失其余项目")

        pasteboard.clearContents()
        let artwork = NSPasteboardItem()
        artwork.setData(nativeData, forType: nativeType)
        artwork.setData(png, forType: .png)
        let emptyProvider = ClipboardEmptyDataProvider()
        artwork.setDataProvider(emptyProvider, forTypes: [.html])
        expectTrue(pasteboard.writeObjects([artwork]))
        expectTrue(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard))
        let snapshot = try ClipboardPasteboardSnapshot.capture(
            from: pasteboard,
            preview: png,
            previewType: .png,
            maximumBytes: Int64(png.count) - 1
        )
        expectTrue(snapshot.count < png.count, "与预览相同的位图不应再存一份")

        pasteboard.clearContents()
        do {
            _ = try ClipboardPasteboardSnapshot.restore(snapshot, to: pasteboard)
            fatalError("引用预览的快照缺少预览时不应写入剪贴板")
        } catch ClipboardPasteboardSnapshotError.missingPreview { }
        expectTrue(try ClipboardPasteboardSnapshot.restore(snapshot, preview: png, to: pasteboard))
        expectEqual(pasteboard.data(forType: .png), png)
        expectEqual(pasteboard.data(forType: nativeType), nativeData)

        // 发给另一台电脑之前把预览图放回快照，那边不需要预览也能还原。
        let standalone = try ClipboardPasteboardSnapshot.embeddingPreview(png, in: snapshot)
        pasteboard.clearContents()
        expectTrue(try ClipboardPasteboardSnapshot.restore(standalone, to: pasteboard))
        expectEqual(pasteboard.data(forType: .png), png)
        expectEqual(pasteboard.data(forType: nativeType), nativeData)
        // 只取其中一种格式，其余的不计入大小。
        let nativeOnly = try ClipboardPasteboardSnapshot.capture(from: pasteboard, only: [nativeType], maximumBytes: Int64(png.count) - 1)
        pasteboard.clearContents()
        expectTrue(try ClipboardPasteboardSnapshot.restore(nativeOnly, to: pasteboard))
        expectEqual(pasteboard.data(forType: nativeType), nativeData)
        expectNil(pasteboard.data(forType: .png))

        let record = try ClipboardRecordFactory.record(
            from: .image(data: png, fileExtension: "png", pasteboardData: snapshot)
        )
        let otherRecord = try ClipboardRecordFactory.record(
            from: .image(data: otherPNG, fileExtension: "png", pasteboardData: snapshot)
        )
        expectFalse(record.contentHash == otherRecord.contentHash, "源数据引用预览时，哈希必须覆盖预览")

        pasteboard.clearContents()
        let unreadable = NSPasteboardItem()
        unreadable.setData(png, forType: .png)
        unreadable.setDataProvider(emptyProvider, forTypes: [nativeType])
        expectTrue(pasteboard.writeObjects([unreadable]))
        do {
            _ = try ClipboardPasteboardSnapshot.capture(from: pasteboard, preview: png, previewType: .png, maximumBytes: 1_000_000)
            fatalError("原生格式读不出时不应保存残缺的源数据")
        } catch ClipboardPasteboardSnapshotError.unreadableRepresentation(let type) {
            expectEqual(type, nativeType.rawValue)
        }

        let legacy = try PropertyListSerialization.data(
            fromPropertyList: ["items": [[["type": nativeType.rawValue, "data": nativeData]]]],
            format: .binary,
            options: 0
        )
        expectTrue(try ClipboardPasteboardSnapshot.restore(legacy, to: pasteboard), "旧版快照应仍可恢复")
        expectEqual(pasteboard.data(forType: nativeType), nativeData)
    }

    @MainActor
    private static func clipboardLegacyAdobeFormatsRoundTripForSmallArtwork() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let nativeTypes = ["Adobe Illustrator 15.0", "AICB"].map { NSPasteboard.PasteboardType($0) }
        let nativeData = Data("grouped editable paths".utf8)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 331, pixelsHigh: 99,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let preview = bitmap.tiffRepresentation!
        pasteboard.declareTypes(nativeTypes + [.tiff], owner: nil)
        for type in nativeTypes {
            expectTrue(pasteboard.setData(nativeData, forType: type))
        }
        expectTrue(pasteboard.setData(preview, forType: .tiff))
        let changeCount = pasteboard.changeCount
        let expectedTypes = pasteboard.types
        expectTrue(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard))
        let snapshot = try ClipboardPasteboardSnapshot.capture(
            from: pasteboard,
            preview: preview,
            previewType: .tiff,
            maximumBytes: ClipboardHistoryLimits.default.maximumImageBytes - Int64(preview.count)
        )
        expectEqual(pasteboard.changeCount, changeCount, "读取原生数据不能覆盖当前剪贴板")
        expectTrue(Int64(snapshot.count + preview.count) < ClipboardHistoryLimits.default.maximumImageBytes)
        expectTrue(try ClipboardPasteboardSnapshot.restore(snapshot, preview: preview, to: pasteboard))
        expectEqual(pasteboard.types, expectedTypes, "旧式 Adobe 格式及其系统别名应保留")
        for type in nativeTypes {
            expectEqual(pasteboard.data(forType: type), nativeData)
        }
        expectEqual(pasteboard.data(forType: .tiff), preview)
    }

    @MainActor
    private static func clipboardEphemeralAndPromiseTypesAreExcludedFromSnapshots() throws {
        final class TestPromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
            func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
                "sample.png"
            }
            func filePromiseProvider(
                _ filePromiseProvider: NSFilePromiseProvider,
                writePromiseTo url: URL,
                completionHandler: @escaping (Error?) -> Void
            ) {
                completionHandler(nil)
            }
        }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let png = try QRCodeImageGenerator.pngData(for: "ephemeral test")

        // 1. Remote clipboard / org.nspasteboard.* / file promise types alone must not trigger snapshot.
        let remoteItem = NSPasteboardItem()
        remoteItem.setData(png, forType: .png)
        remoteItem.setData(Data(), forType: NSPasteboard.PasteboardType("com.apple.is-remote-clipboard"))
        remoteItem.setString("com.apple.Preview", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        remoteItem.setString("public.png", forType: NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type"))
        expectTrue(pasteboard.writeObjects([remoteItem]))
        expectFalse(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard), "ephemeral/promise markers must not trigger snapshot")

        let promiseDelegate = TestPromiseDelegate()
        let promiseProvider = NSFilePromiseProvider(fileType: "public.png", delegate: promiseDelegate)
        let pngItem = NSPasteboardItem()
        pngItem.setData(png, forType: .png)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([promiseProvider, pngItem]))
        expectFalse(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard), "pure file-promise secondary item must not trigger snapshot")

        // 2. When alongside real native artwork, ephemeral types must be skipped during capture.
        let nativeType = NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")
        let nativeData = Data("editable vector".utf8)
        let mixed = NSPasteboardItem()
        mixed.setData(nativeData, forType: nativeType)
        mixed.setData(png, forType: .png)
        mixed.setData(Data(), forType: NSPasteboard.PasteboardType("com.apple.is-remote-clipboard"))
        mixed.setString("com.adobe.illustrator", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        mixed.setData(Data([1, 2, 3, 4, 5, 6, 7, 8]), forType: NSPasteboard.PasteboardType("com.apple.pasteboard.NSFilePromiseID"))
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([mixed]))
        expectTrue(ClipboardPasteboardSnapshot.needsSnapshot(pasteboard))
        let snapshot = try ClipboardPasteboardSnapshot.capture(
            from: pasteboard,
            preview: png,
            previewType: .png,
            maximumBytes: 1_000_000
        )
        pasteboard.clearContents()
        expectTrue(try ClipboardPasteboardSnapshot.restore(snapshot, preview: png, to: pasteboard))
        let restoredTypes = Set((pasteboard.pasteboardItems?.first?.types ?? []).map(\.rawValue))
        expectTrue(restoredTypes.contains(nativeType.rawValue))
        expectTrue(restoredTypes.contains(NSPasteboard.PasteboardType.png.rawValue))
        expectFalse(restoredTypes.contains("com.apple.is-remote-clipboard"))
        expectFalse(restoredTypes.contains("org.nspasteboard.source"))
        expectFalse(restoredTypes.contains("com.apple.pasteboard.NSFilePromiseID"))

        // 3. Legacy snapshots that already stored dead NSFilePromise* types must strip them on restore.
        let legacyWithPromises = try PropertyListSerialization.data(
            fromPropertyList: [
                "items": [[
                    ["type": NSPasteboard.PasteboardType.png.rawValue, "data": png],
                    ["type": "com.apple.NSFilePromiseItemMetaData", "data": Data("meta".utf8)],
                    ["type": "com.apple.pasteboard.NSFilePromiseID", "data": Data([1, 2, 3, 4, 5, 6, 7, 8])],
                    ["type": "com.apple.pasteboard.promised-file-content-type", "data": Data("public.png".utf8)],
                    ["type": "com.apple.is-remote-clipboard", "data": Data()],
                    ["type": "org.nspasteboard.source", "data": Data("com.example.old".utf8)]
                ]]
            ],
            format: .binary,
            options: 0
        )
        pasteboard.clearContents()
        expectTrue(try ClipboardPasteboardSnapshot.restore(legacyWithPromises, to: pasteboard))
        let legacyRestoredTypes = Set((pasteboard.pasteboardItems?.first?.types ?? []).map(\.rawValue))
        expectEqual(legacyRestoredTypes, [NSPasteboard.PasteboardType.png.rawValue])
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver]
        expectTrue((receivers ?? []).isEmpty, "restored legacy snapshot must never advertise a dead NSFilePromiseReceiver")
    }

    @MainActor
    private static func clipboardPDFArtworkPreviewAndDetection() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let pdfView = NSView(frame: NSRect(x: 0, y: 0, width: 331, height: 99))
        let pdfData = pdfView.dataWithPDF(inside: pdfView.bounds)
        let aicbType = NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")
        let aicbData = Data("AICB-layers".utf8)

        // 1. PDF + AICB without TIFF/PNG -> detected, preview renders PNG, snapshot restores original without synthetic PNG.
        let pdfOnly = NSPasteboardItem()
        pdfOnly.setData(aicbData, forType: aicbType)
        pdfOnly.setData(pdfData, forType: .pdf)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([pdfOnly]))
        expectTrue(ClipboardPasteboardSnapshot.shouldCapturePDFArtwork(pasteboard))
        let preview = ClipboardPasteboardSnapshot.renderPDFPreview(from: pdfData)
        expectTrue(preview != nil && !preview!.isEmpty)
        let snapshot = try ClipboardPasteboardSnapshot.capture(
            from: pasteboard,
            preview: preview,
            previewType: nil,
            maximumBytes: 1_000_000
        )
        pasteboard.clearContents()
        expectTrue(try ClipboardPasteboardSnapshot.restore(snapshot, preview: preview, to: pasteboard))
        expectEqual(pasteboard.data(forType: aicbType), aicbData)
        expectEqual(pasteboard.data(forType: .pdf), pdfData)
        expectFalse((pasteboard.pasteboardItems?.first?.types ?? []).contains(.png), "synthetic preview PNG must not be injected on restore")

        // 2. PDF + AICB + SVG text -> detected as artwork.
        let pdfWithSVG = NSPasteboardItem()
        pdfWithSVG.setData(aicbData, forType: aicbType)
        pdfWithSVG.setData(pdfData, forType: .pdf)
        pdfWithSVG.setString("<svg></svg>", forType: .string)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([pdfWithSVG]))
        expectTrue(ClipboardPasteboardSnapshot.shouldCapturePDFArtwork(pasteboard))

        // 3. Rich text with PDF + RTF + plain string (no vector/native type) -> NOT stolen from text capture.
        let richText = NSPasteboardItem()
        richText.setString("Hello document", forType: .string)
        richText.setData(Data("{\\rtf1 Hello}".utf8), forType: .rtf)
        richText.setData(pdfData, forType: .pdf)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([richText]))
        expectFalse(ClipboardPasteboardSnapshot.shouldCapturePDFArtwork(pasteboard))
    }

    /// 回归测试：剪贴板项目数据必须单次读取且无强制解包，即使延迟供给在首次读取时失效或剪贴板被并发清空也不会触发 SIGTRAP。
    @MainActor
    private static func clipboardFirstNonEmptyDataReadsOnceWithoutForceUnwrap() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let png = try QRCodeImageGenerator.pngData(for: "single-read pasteboard item")

        // 1. 延迟供给只会被请求 1 次（旧 `lazy.compactMap(...).first` 会请求 2 次，若首次供给后剪贴板代数变化则第 2 次返回 nil 触发强制解包崩溃）。
        let provider = ClipboardOneShotInvalidatingProvider(data: png)
        let promisedItem = NSPasteboardItem()
        promisedItem.setDataProvider(provider, forTypes: [.png])
        expectTrue(pasteboard.writeObjects([promisedItem]))
        let liveItems = pasteboard.pasteboardItems ?? []
        let firstRead = ClipboardPasteboardSnapshot.firstNonEmptyData(
            forType: .png,
            in: liveItems,
            fallback: pasteboard
        )
        expectEqual(provider.provideCount, 1, "每个 NSPasteboardItem 在单轮读取中最多只应触发一次跨进程数据请求")
        if firstRead != nil {
            expectEqual(firstRead, png)
        }

        // 2. 已持有的旧 NSPasteboardItem 在剪贴板被外部应用清空/覆写后变成失效句柄时，安全返回 nil 或新内容而不崩溃。
        pasteboard.clearContents()
        expectNil(
            ClipboardPasteboardSnapshot.firstNonEmptyData(
                forType: .png,
                in: liveItems,
                fallback: pasteboard
            )
        )

        // 3. 跳过空数据/不可读的前序项目，返回后续项目或剪贴板回退中的真实非空字节。
        let emptyItem = NSPasteboardItem()
        emptyItem.setData(Data(), forType: .png)
        let unreadableItem = NSPasteboardItem()
        unreadableItem.setDataProvider(ClipboardEmptyDataProvider(), forTypes: [.png])
        let validItem = NSPasteboardItem()
        validItem.setData(png, forType: .png)
        pasteboard.clearContents()
        expectTrue(pasteboard.writeObjects([emptyItem, unreadableItem, validItem]))
        expectEqual(
            ClipboardPasteboardSnapshot.firstNonEmptyData(
                forType: .png,
                in: pasteboard.pasteboardItems ?? [],
                fallback: pasteboard
            ),
            png
        )
        pasteboard.clearContents()
        expectTrue(pasteboard.setData(png, forType: .png))
        expectEqual(
            ClipboardPasteboardSnapshot.firstNonEmptyData(
                forType: .png,
                in: [],
                fallback: pasteboard
            ),
            png
        )
    }

    private static func clotheslineDropQuartzYConversion() {
        // Primary screen height = 1080
        expectEqual(ClotheslineDropPolicy.quartzY(fromAppKitY: 1080, primaryScreenHeight: 1080), 0)
        expectEqual(ClotheslineDropPolicy.quartzY(fromAppKitY: 0, primaryScreenHeight: 1080), 1080)
        expectEqual(ClotheslineDropPolicy.quartzY(fromAppKitY: 300, primaryScreenHeight: 1080), 780)
        // Secondary display above primary (AppKit y > 1080 -> Quartz y < 0)
        expectEqual(ClotheslineDropPolicy.quartzY(fromAppKitY: 1200, primaryScreenHeight: 1080), -120)
        // Secondary display below primary (AppKit y < 0 -> Quartz y > 1080)
        expectEqual(ClotheslineDropPolicy.quartzY(fromAppKitY: -200, primaryScreenHeight: 1080), 1280)
    }

    /// 附件重启后仍可读取，参与 SQLite/JSON 容量预算，并随过期记录回收。
    @MainActor
    private static func clipboardSourceDataCountsTowardBudgetsAndCleanup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-source-data-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let png = try QRCodeImageGenerator.pngData(for: "source storage")
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setData(Data("editable layers".utf8), forType: NSPasteboard.PasteboardType("com.adobe.illustrator.aicb"))
        expectTrue(pasteboard.writeObjects([item]))
        let snapshot = try ClipboardPasteboardSnapshot.capture(from: pasteboard, maximumBytes: 1_000_000)
        var record = try ClipboardRecordFactory.record(
            from: .image(data: png, fileExtension: "png", pasteboardData: snapshot)
        )
        let imageURL = directory.appendingPathComponent(record.contentHash)
        try png.write(to: imageURL)
        let snapshotURL = ClipboardImageStorage.pasteboardURL(for: imageURL)
        try snapshot.write(to: snapshotURL)
        record.imagePath = imageURL.path
        record.createdAt = Date().addingTimeInterval(-10 * 86_400)
        let size = Int64(png.count + snapshot.count)
        expectEqual(ClipboardImageStorage.size(at: imageURL), size, "源数据文件大小统计错误")
        let limits = ClipboardHistoryLimits(retentionDays: 0)
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"), imageDirectory: directory)
        try store.open()
        _ = try store.upsertRecord(record, limits: limits)
        store.close()
        try store.open()
        expectEqual(try store.fetchUsage().imageBytes, size, "SQLite 重启后的源数据容量统计错误")
        let loaded = try store.fetchHistoryPage(HistoryQuery(limit: 10)).records.first!
        expectTrue(try ClipboardPasteboardSnapshot.restore(
            Data(contentsOf: ClipboardImageStorage.pasteboardURL(for: directory.appendingPathComponent(loaded.imagePath!))),
            to: pasteboard
        ))
        expectEqual(pasteboard.data(forType: NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")), Data("editable layers".utf8))
        let preview = ClipboardHistoryBudget.cleanupPreview(
            records: [record],
            limits: ClipboardHistoryLimits(retentionDays: 0, maximumImageDiskBytes: size - 1)
        )
        expectEqual(preview.imageBytes, size, "JSON 清理预览未统计源数据容量")
        _ = try store.upsertRecord(record, limits: ClipboardHistoryLimits(retentionDays: 1))
        expectFalse(FileManager.default.fileExists(atPath: imageURL.path))
        expectFalse(FileManager.default.fileExists(atPath: snapshotURL.path))

        let oversized = Data(count: Int(ClipboardHistoryLimits.default.maximumImageBytes))
        do {
            _ = try ClipboardRecordFactory.record(from: .image(data: png, fileExtension: "png", pasteboardData: oversized))
            fatalError("源数据应计入单张图片预算")
        } catch ClipboardRecordFactoryError.imageTooLarge { }
    }

    private static func urlTextIsClassifiedAsLink() throws {
        let payload = ClipboardPayload.text("https://example.com/ticket/123")

        let record = try ClipboardRecordFactory.record(from: payload, now: .constant)

        expectEqual(record.kind, .link)
        expectEqual(record.urlString, "https://example.com/ticket/123")
        expectEqual(record.preview, "https://example.com/ticket/123")
    }

    private static func plainTextIsClassifiedAsText() throws {
        let payload = ClipboardPayload.text("fix parser state")

        let record = try ClipboardRecordFactory.record(from: payload, now: .constant)

        expectEqual(record.kind, .text)
        expectEqual(record.text, "fix parser state")
        expectNil(record.urlString)
    }

    private static func filePathsAreStoredAsFileRecords() throws {
        let record = try ClipboardRecordFactory.record(
            from: .files(["/Users/me/report.pdf", "relative/ignored.txt", "/Users/me/Folder"]),
            now: .constant
        )
        expectEqual(record.kind, .file)
        expectEqual(record.text, "/Users/me/report.pdf\n/Users/me/Folder")
        expectEqual(record.preview, "report.pdf、Folder")
        expectNil(record.imagePath)

        let same = try ClipboardRecordFactory.record(
            from: .files(["/Users/me/report.pdf", "/Users/me/Folder"]),
            now: .constant.addingTimeInterval(1)
        )
        expectEqual(record.contentHash, same.contentHash, "same paths deduplicate")

        do {
            _ = try ClipboardRecordFactory.record(from: .files(["relative.txt"]), now: .constant)
            expectTrue(false, "paths without an absolute prefix should be rejected")
        } catch ClipboardRecordFactoryError.emptyFiles {
        }
    }

    private static func sqliteFileRecordsRoundTripAndFilterByKind() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        defer { store.close() }

        let limits = ClipboardHistoryLimits(retentionDays: 0)
        let file = try ClipboardRecordFactory.record(from: .files(["/tmp/invoice.pdf"]), now: .constant)
        let text = try ClipboardRecordFactory.record(from: .text("hello"), now: .constant.addingTimeInterval(1))
        _ = try store.upsertRecord(file, limits: limits)
        _ = try store.upsertRecord(text, limits: limits)

        let files = try store.fetchHistoryPage(HistoryQuery(kind: .file, limit: 10))
        expectEqual(files.records.map(\.id), [file.id])
        expectEqual(files.records.first?.text, "/tmp/invoice.pdf")
        let all = try store.fetchHistoryPage(HistoryQuery(limit: 10))
        expectEqual(all.totalCount, 2)
        let found = try store.fetchHistoryPage(HistoryQuery(query: "invoice", limit: 10))
        expectEqual(found.records.map(\.id), [file.id], "file names are searchable")
    }

    private static func duplicateClipboardContentIsIgnored() throws {
        var store = InMemoryClipboardStore()
        let first = try ClipboardRecordFactory.record(from: .text("same"), now: .constant)
        let duplicate = try ClipboardRecordFactory.record(from: .text("same"), now: .constant.addingTimeInterval(1))

        expectTrue(store.insertIfNew(first))
        expectFalse(store.insertIfNew(duplicate))
        expectEqual(store.records.count, 1)
    }

    private static func clipboardHistoryBudgetUpsertsAndBounds() throws {
        var records: [ClipboardRecord] = []
        let first = ClipboardRecord.fixture(
            kind: .text,
            preview: "one",
            text: "one",
            contentHash: "same",
            createdAt: .constant,
            lastUsedAt: .constant.addingTimeInterval(1)
        )
        ClipboardHistoryBudget.upsert(first, in: &records, maximumRecordCount: 3, maximumTotalTextBytes: 7)
        let duplicate = ClipboardRecord.fixture(
            kind: .text,
            preview: "updated",
            text: "updated",
            contentHash: "same",
            createdAt: .constant.addingTimeInterval(2)
        )
        let update = ClipboardHistoryBudget.upsert(
            duplicate,
            in: &records,
            maximumRecordCount: 3,
            maximumTotalTextBytes: 7
        )
        expectTrue(update.isDuplicate)
        expectEqual(records.first?.id, first.id)
        expectEqual(records.first?.text, "updated")
        expectEqual(records.first?.lastUsedAt, first.lastUsedAt)

        for value in ["two", "three", "four"] {
            let record = ClipboardRecord.fixture(
                kind: .text,
                preview: value,
                text: value,
                contentHash: value,
                createdAt: .constant
            )
            ClipboardHistoryBudget.upsert(record, in: &records, maximumRecordCount: 3, maximumTotalTextBytes: 7)
        }
        expectTrue(records.count <= 3)
        expectTrue(records.reduce(0) { $0 + ($1.text?.utf8.count ?? 0) } <= 7)
    }

    private static func oversizedClipboardTextIsRejected() throws {
        let oversized = String(repeating: "x", count: ClipboardHistoryBudget.maximumTextItemBytes + 1)
        do {
            _ = try ClipboardRecordFactory.record(from: .text(oversized), now: .constant)
            expectTrue(false, "oversized text should be rejected")
        } catch ClipboardRecordFactoryError.textTooLarge(let maximumBytes) {
            expectEqual(maximumBytes, ClipboardHistoryBudget.maximumTextItemBytes)
        }
    }

    private static func emptyClipboardPayloadsAreRejected() throws {
        do {
            _ = try ClipboardRecordFactory.record(from: .text(" \n\t"), now: .constant)
            expectTrue(false, "blank clipboard text should be rejected")
        } catch ClipboardRecordFactoryError.emptyText {
            // expected
        }

        do {
            _ = try ClipboardRecordFactory.record(
                from: .image(data: Data(), fileExtension: "png"),
                now: .constant
            )
            expectTrue(false, "empty clipboard image should be rejected")
        } catch ClipboardRecordFactoryError.emptyImage {
            // expected
        }
    }

    private static func invalidClipboardImageIsRejected() throws {
        do {
            _ = try ClipboardRecordFactory.record(
                from: .image(data: Data("not-an-image".utf8), fileExtension: "png"),
                now: .constant
            )
            expectTrue(false, "invalid image data should be rejected before hashing or storage")
        } catch ClipboardRecordFactoryError.invalidImage {
            // expected
        }
    }

    private static func persistenceStoreRecoversFromBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONDatabaseStore(databaseURL: directory.appendingPathComponent("database.json"))
        let record = ClipboardRecord.fixture(kind: .text, preview: "backup", text: "backup", createdAt: .constant)
        try store.save(PersistentDatabase(records: [PersistentClipboardRecord(record: record)]))
        try store.save(PersistentDatabase())
        let databaseMode = try FileManager.default.attributesOfItem(
            atPath: store.databaseURL.path
        )[.posixPermissions] as? NSNumber
        let backupMode = try FileManager.default.attributesOfItem(
            atPath: store.backupURL.path
        )[.posixPermissions] as? NSNumber
        let directoryMode = try FileManager.default.attributesOfItem(
            atPath: directory.path
        )[.posixPermissions] as? NSNumber
        expectEqual(databaseMode?.intValue ?? -1, 0o600)
        expectEqual(backupMode?.intValue ?? -1, 0o600)
        expectEqual(directoryMode?.intValue ?? -1, 0o700)
        try Data("not-json".utf8).write(to: store.databaseURL, options: [.atomic])

        let recovered = store.loadRecoveringFromBackup()
        expectEqual(recovered.database?.records.first?.preview, "backup")
        if case .recoveredFromBackup = recovered.state {
            // expected
        } else {
            expectTrue(false, "database should recover from the last good backup")
        }
        let quarantined = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).contains { $0.lastPathComponent.contains(".corrupt.json") }
        expectTrue(quarantined, "corrupt main database should be preserved")

        let runtimeDirectory = directory.appendingPathComponent("runtime", isDirectory: true)
        try FileManager.default.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
        let runtimeStore = JSONDatabaseStore(
            databaseURL: runtimeDirectory.appendingPathComponent("database.json")
        )
        try runtimeStore.save(PersistentDatabase(records: [PersistentClipboardRecord(record: record)]))
        let runtimeCorruptData = Data("corrupted-while-running".utf8)
        try runtimeCorruptData.write(to: runtimeStore.databaseURL, options: [.atomic])
        try runtimeStore.save(PersistentDatabase())
        let preservedRuntimeCorrupt = try FileManager.default.contentsOfDirectory(
            at: runtimeDirectory,
            includingPropertiesForKeys: nil
        ).first { $0.lastPathComponent.contains(".corrupt.json") }
        expectTrue(preservedRuntimeCorrupt != nil, "runtime corruption should be quarantined before save")
        if let preservedRuntimeCorrupt {
            expectEqual(try Data(contentsOf: preservedRuntimeCorrupt), runtimeCorruptData)
        }

        let isolatedDirectory = directory.appendingPathComponent("isolated", isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedDirectory, withIntermediateDirectories: true)
        let isolatedStore = JSONDatabaseStore(
            databaseURL: isolatedDirectory.appendingPathComponent("database.json")
        )
        let corruptData = Data("still-recoverable".utf8)
        try corruptData.write(to: isolatedStore.databaseURL)
        let corruptResult = isolatedStore.loadRecoveringFromBackup()
        if case .corrupt = corruptResult.state {
            // expected
        } else {
            expectTrue(false, "unrecoverable database should enter protected corrupt state")
        }
        expectEqual(try Data(contentsOf: isolatedStore.databaseURL), corruptData)

        try isolatedStore.save(
            PersistentDatabase(schemaVersion: PersistentDatabase.currentSchemaVersion + 1)
        )
        let futureResult = isolatedStore.loadRecoveringFromBackup()
        if case .corrupt = futureResult.state {
            // expected: a newer schema must never be silently downgraded.
        } else {
            expectTrue(false, "future schema should be protected as corrupt")
        }
    }

    private static func sqliteStoreMigratesAndPagesWithoutDataLoss() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("database.sqlite3")
        let store = SQLiteDatabaseStore(databaseURL: url)
        try store.open()
        let first = ClipboardRecord.fixture(kind: .text, preview: "alpha", text: "alpha", createdAt: .constant)
        let second = ClipboardRecord.fixture(kind: .text, preview: "beta", text: "beta", contentHash: first.contentHash, createdAt: .constant.addingTimeInterval(1))
        let todo = TodoItem(title: "todo", categoryPath: "最近待办", createdAt: .constant)
        let database = PersistentDatabase(
            records: [PersistentClipboardRecord(record: first), PersistentClipboardRecord(record: second)],
            todos: [PersistentTodoItem(todo: todo)],
            settings: PersistentSettings()
        )
        let report = try store.performMigration(from: database)
        expectEqual(report.recordCount, 2, "migration record count")
        expectEqual(report.todoCount, 1, "migration todo count")
        let loaded = try store.load(page: HistoryQuery(limit: 1))
        expectEqual(loaded.historyPage.records.count, 1, "page count")
        expectTrue(loaded.historyPage.hasMore, "page has more")
        expectEqual(loaded.usage.recordCount, 2, "usage count")
        expectEqual(loaded.settings.historyLimits, ClipboardHistoryLimits.default, "settings round trip")
        let duplicate = ClipboardRecord.fixture(id: UUID(), kind: .text, preview: "alpha updated", text: "alpha updated", contentHash: first.contentHash, createdAt: .constant.addingTimeInterval(3))
        let noRetention = ClipboardHistoryLimits(retentionDays: 0)
        _ = try store.upsertRecord(duplicate, limits: noRetention)
        let afterUpsert = try store.fetchHistoryPage(HistoryQuery(limit: 10))
        expectEqual(afterUpsert.totalCount, 2, "upsert total")
        expectEqual(afterUpsert.records.first?.id, second.id, "upsert preserves newest duplicate id")
        let tight = ClipboardHistoryLimits(retentionDays: 0, maximumRecordCount: 1, maximumTextItemBytes: 1 * 1024 * 1024, maximumTotalTextBytes: 16 * 1024 * 1024, maximumImageBytes: 10 * 1024 * 1024, maximumImagePixels: 40_000_000, maximumImageDiskBytes: 1 * 1024 * 1024 * 1024)
        let removed = try store.enforceBudgets(limits: tight)
        expectEqual(removed.recordCount, 1, "cleanup removed")
        expectEqual(try store.fetchUsage().recordCount, 1, "cleanup remaining")
        try store.makeBackup()
        store.close()
    }

    private static func historyLimitsValidateAndExposeRisk() throws {
        expectEqual(ClipboardHistoryLimits.default.maximumRecordCount, 10_000)
        expectFalse(ClipboardHistoryLimits.default.exceedsDefaultRiskThreshold)
        expectTrue(ClipboardHistoryLimits(maximumRecordCount: 50_000).exceedsDefaultRiskThreshold)
        let minimum = ClipboardHistoryLimits(
            retentionDays: 0,
            maximumRecordCount: 1,
            maximumTextItemBytes: 1 * 1024 * 1024,
            maximumTotalTextBytes: 16 * 1024 * 1024,
            maximumImageBytes: 1 * 1024 * 1024,
            maximumImagePixels: 1_000_000,
            maximumImageDiskBytes: 1 * 1024 * 1024 * 1024
        )
        expectEqual(try minimum.validated(), minimum, "minimum history budgets")
        expectTrue(minimum.isPermanent, "zero retention means permanent")
        let maximum = ClipboardHistoryLimits(
            retentionDays: 3_650,
            maximumRecordCount: 100_000,
            maximumTextItemBytes: 64 * 1024 * 1024,
            maximumTotalTextBytes: 16 * 1024 * 1024 * 1024,
            maximumImageBytes: 512 * 1024 * 1024,
            maximumImagePixels: 250_000_000,
            maximumImageDiskBytes: 1024 * 1024 * 1024 * 1024
        )
        expectEqual(try maximum.validated(), maximum, "maximum history budgets")
        do {
            _ = try ClipboardHistoryLimits(maximumTextItemBytes: 17 * 1024 * 1024, maximumTotalTextBytes: 16 * 1024 * 1024).validated()
            expectTrue(false, "inconsistent text budgets should be rejected")
        } catch ClipboardHistoryLimitsError.inconsistent(field: .totalTextBytes) {
            // expected
        }
        do {
            _ = try ClipboardHistoryLimits(retentionDays: 3_651).validated()
            expectTrue(false, "retention above ten years should be rejected")
        } catch ClipboardHistoryLimitsError.outOfRange(field: .retentionDays) {
            // expected
        }

        let partialJSON = Data(#"{"maximumRecordCount":25000}"#.utf8)
        let partial = try JSONDecoder().decode(ClipboardHistoryLimits.self, from: partialJSON)
        expectEqual(partial.maximumRecordCount, 25_000)
        expectEqual(partial.maximumTextItemBytes, ClipboardHistoryLimits.defaultTextItemBytes)
    }

    private static func historyBudgetInputValidationIsStrict() throws {
        expectEqual(
            try HistoryBudgetInputParser.parseUnsignedInteger(
                "10,000",
                range: 1...100_000,
                groupingSeparator: ","
            ),
            10_000
        )
        expectEqual(
            try HistoryBudgetInputParser.parseUnsignedInteger(
                " 64 ",
                range: 1...64,
                groupingSeparator: ","
            ),
            64
        )
        for invalid in ["", "-1", "+1", "1.5", "1e3", "1a", "1,00", "12,34,567", "1,,000"] {
            do {
                _ = try HistoryBudgetInputParser.parseUnsignedInteger(
                    invalid,
                    range: 0...100_000,
                    groupingSeparator: ","
                )
                expectTrue(false, "invalid budget input should fail: \(invalid)")
            } catch {
                // expected
            }
        }
        do {
            _ = try HistoryBudgetInputParser.parseUnsignedInteger(
                "100001",
                range: 1...100_000,
                groupingSeparator: ","
            )
            expectTrue(false, "out-of-range input should fail")
        } catch HistoryBudgetInputError.outOfRange {
            // expected
        }
        do {
            _ = try HistoryBudgetInputParser.scaled(Int64.max, by: 1024)
            expectTrue(false, "unit conversion overflow should fail")
        } catch HistoryBudgetInputError.overflow {
            // expected
        }
    }

    /// 菜单栏图标开关：默认开启，关闭后能随设置持久化往返；旧配置缺字段时也默认开启。
    private static func menuBarIconSettingDefaultsAndPersists() throws {
        expectTrue(AppSettings().showMenuBarIcon, "menu bar icon shows by default")
        var settings = AppSettings()
        settings.openSettingsHotKey = HotKey(keyCode: 43, modifierFlags: 0x0018_0000)
        settings.showMenuBarIcon = false
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectFalse(decoded.showMenuBarIcon, "hidden menu bar icon setting round-trips")
        let legacy = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"schemaVersion":1}"#.utf8)).domainSettings
        expectTrue(legacy.showMenuBarIcon, "legacy settings default to visible icon")
        expectTrue(
            AppSettingsChange(previous: AppSettings(), next: settings).menuBarIconChanged,
            "toggling menu bar icon is reported as a settings change"
        )
        expectFalse(
            AppSettingsChange(previous: AppSettings(), next: AppSettings()).menuBarIconChanged,
            "unchanged menu bar icon setting reports no change"
        )

        // 没有「打开设置」快捷键时图标始终显示：读到这样的配置、快捷键被清空或被占用都会恢复。
        let unreachable = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"schemaVersion":1,"showMenuBarIcon":false}"#.utf8)
        ).domainSettings
        expectTrue(unreachable.showMenuBarIcon, "icon cannot stay hidden without an open-settings shortcut")
        settings.normalizeMenuBarIcon()
        expectFalse(settings.showMenuBarIcon, "icon stays hidden while the shortcut is assigned")
        settings.openSettingsHotKey = .unset
        settings.normalizeMenuBarIcon()
        expectTrue(settings.showMenuBarIcon, "clearing the shortcut brings the icon back")
        settings.openSettingsHotKey = HotKey(keyCode: 43, modifierFlags: 0x0018_0000)
        settings.normalizeMenuBarIcon()
        expectTrue(settings.showMenuBarIcon, "assigning a shortcut again does not hide the icon by itself")
    }

    private static func sqliteUpdateLastUsedPromotesRecordToFront() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-promote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        defer { store.close() }

        let older = ClipboardRecord.fixture(
            kind: .text,
            preview: "older",
            text: "older",
            createdAt: .constant
        )
        let newer = ClipboardRecord.fixture(
            kind: .text,
            preview: "newer",
            text: "newer",
            createdAt: .constant.addingTimeInterval(1)
        )
        let limits = ClipboardHistoryLimits(retentionDays: 0)
        _ = try store.upsertRecord(older, limits: limits)
        _ = try store.upsertRecord(newer, limits: limits)

        let before = try store.fetchHistoryPage(HistoryQuery(limit: 1))
        expectEqual(before.records.first?.id, newer.id, "newest copy is first before reuse")

        let reusedAt = Date.constant.addingTimeInterval(2)
        try store.updateLastUsed(id: older.id, date: reusedAt)

        let after = try store.fetchHistoryPage(HistoryQuery(limit: 1))
        expectEqual(after.records.first?.id, older.id, "reused record is first")
        expectEqual(after.records.first?.createdAt, reusedAt, "reuse bumps createdAt")
        expectEqual(after.records.first?.lastUsedAt, reusedAt, "reuse stamps lastUsedAt")
        expectEqual(after.totalCount, 2, "reuse does not duplicate the record")
    }

    /// 开启「粘贴后保持原位」时只更新最近使用时间，不改创建时间也不挪动历史顺序。
    private static func sqliteUpdateLastUsedPreservesOrderWhenRequested() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-preserve-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        defer { store.close() }

        let older = ClipboardRecord.fixture(
            kind: .text,
            preview: "older",
            text: "older",
            createdAt: .constant
        )
        let newer = ClipboardRecord.fixture(
            kind: .text,
            preview: "newer",
            text: "newer",
            createdAt: .constant.addingTimeInterval(1)
        )
        let limits = ClipboardHistoryLimits(retentionDays: 0)
        _ = try store.upsertRecord(older, limits: limits)
        _ = try store.upsertRecord(newer, limits: limits)

        let reusedAt = Date.constant.addingTimeInterval(2)
        try store.updateLastUsed(id: older.id, date: reusedAt, preserveOrder: true)

        let page = try store.fetchHistoryPage(HistoryQuery(limit: 10))
        expectEqual(page.records.map(\.id), [newer.id, older.id], "preserveOrder keeps original history order")
        expectEqual(page.totalCount, 2, "preserveOrder does not duplicate the record")
        let preserved = try store.fetchRecord(id: older.id)
        expectEqual(preserved?.createdAt, older.createdAt, "preserveOrder keeps createdAt")
        expectEqual(preserved?.lastUsedAt, reusedAt, "preserveOrder still stamps lastUsedAt")

        // 设置默认关闭（旧行为），显式开启后能随设置持久化往返；旧配置缺少该字段时为 false。
        expectFalse(AppSettings().keepHistoryOrderAfterPaste)
        var settings = AppSettings()
        settings.keepHistoryOrderAfterPaste = true
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectTrue(decoded.keepHistoryOrderAfterPaste)
        let legacy = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"schemaVersion":1}"#.utf8)).domainSettings
        expectFalse(legacy.keepHistoryOrderAfterPaste)
    }

    private static func sqliteIncrementalCRUDAndMigrationRollback() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-crud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()

        let first = ClipboardRecord.fixture(
            kind: .text,
            preview: "first",
            text: "first",
            createdAt: .constant
        )
        var invalidTodo = PersistentTodoItem(todo: TodoItem(title: "bad", categoryPath: "最近待办"))
        invalidTodo.priorityRawValue = "unsupported"
        do {
            _ = try store.performMigration(from: PersistentDatabase(
                records: [PersistentClipboardRecord(record: first)],
                todos: [invalidTodo]
            ))
            expectTrue(false, "invalid migration row should roll back")
        } catch {
            expectEqual(try store.fetchUsage().recordCount, 0, "failed migration leaves no partial rows")
        }

        _ = try store.performMigration(from: PersistentDatabase(records: [PersistentClipboardRecord(record: first)]))
        let second = ClipboardRecord.fixture(
            kind: .text,
            preview: "second",
            text: "second",
            createdAt: .constant.addingTimeInterval(1)
        )
        _ = try store.upsertRecord(second, limits: ClipboardHistoryLimits(retentionDays: 0))
        let firstPage = try store.fetchHistoryPage(HistoryQuery(limit: 1))
        expectTrue(firstPage.nextCursor != nil, "first page exposes a cursor")
        let secondPage = try store.fetchHistoryPage(HistoryQuery(limit: 1, cursor: firstPage.nextCursor))
        expectEqual(secondPage.records.first?.id, first.id, "cursor page is stable")

        var todo = TodoItem(title: "todo", categoryPath: "最近待办", createdAt: .constant)
        try store.saveTodo(todo)
        todo.title = "updated"
        try store.saveTodo(todo)
        expectEqual(try store.load().todos.first?.title, "updated")
        try store.deleteTodo(id: todo.id)
        expectEqual(try store.load().todos.count, 0)

        let qr = QRCodeRecord(content: "value", imagePath: "missing.png", createdAt: .constant)
        try store.saveQRCode(qr)
        expectEqual(try store.load().qrCodes.first?.id, qr.id)
        try store.deleteQRCode(id: qr.id)
        expectEqual(try store.load().qrCodes.count, 0)

        var cancellationChecks = 0
        do {
            _ = try store.fetchHistoryPage(
                HistoryQuery(query: "first", limit: 10),
                isCancelled: {
                    cancellationChecks += 1
                    return cancellationChecks > 1
                }
            )
            expectTrue(false, "cancelled fuzzy search should throw")
        } catch is CancellationError {
            // expected
        }
    }

    private static func sqliteLargeHistoryOpensWithBoundedPage() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        let base = Date.constant
        let records = (0..<100_000).map { index in
            PersistentClipboardRecord(record: ClipboardRecord.fixture(
                kind: .text,
                preview: "synthetic \(index)",
                text: "synthetic \(index)",
                contentHash: "synthetic-\(index)",
                createdAt: base.addingTimeInterval(TimeInterval(index))
            ))
        }
        _ = try store.performMigration(from: PersistentDatabase(records: records))
        let loaded = try store.load(page: HistoryQuery(limit: 200))
        expectEqual(loaded.usage.recordCount, 100_000)
        expectEqual(loaded.historyPage.records.count, 200)
        expectTrue(loaded.historyPage.hasMore)
        expectTrue(loaded.historyPage.nextCursor != nil)
        try store.setFavorite(id: records[0].id, date: Date())
        let saved = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 5))
        expectEqual(saved.records.map(\.id), [records[0].id], "较早收藏不能被首页窗口遗漏")
    }

    private static func sqliteImageBudgetDeletesCommittedOrphanImmediately() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-images-\(UUID().uuidString)", isDirectory: true)
        let images = directory.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(
            databaseURL: directory.appendingPathComponent("database.sqlite3"),
            imageDirectory: images
        )
        try store.open()
        let fileBytes: UInt64 = 400 * 1024 * 1024
        let urls = (0..<3).map { images.appendingPathComponent("image-\($0).png") }
        for url in urls {
            FileManager.default.createFile(atPath: url.path, contents: Data())
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: fileBytes)
            try handle.close()
        }
        let limits = ClipboardHistoryLimits(
            retentionDays: 0,
            maximumImageBytes: 512 * 1024 * 1024,
            maximumImageDiskBytes: 1 * 1024 * 1024 * 1024
        )
        var lastCleanup = HistoryCleanupPreview()
        for index in urls.indices {
            let record = ClipboardRecord.fixture(
                kind: .image,
                preview: "image \(index)",
                imagePath: urls[index].path,
                contentHash: "image-\(index)",
                createdAt: .constant.addingTimeInterval(TimeInterval(index))
            )
            lastCleanup = try store.upsertRecord(record, limits: limits)
        }
        expectEqual(lastCleanup.recordCount, 1)
        expectFalse(FileManager.default.fileExists(atPath: urls[0].path))
        expectTrue(FileManager.default.fileExists(atPath: urls[1].path))
        expectTrue(FileManager.default.fileExists(atPath: urls[2].path))
        expectEqual(try store.fetchUsage().imageBytes, Int64(800 * 1024 * 1024))
    }

    private static func sqliteSearchKeepsSubsequenceSemanticsAndRejectsStaleCleanup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-sqlite-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        let first = ClipboardRecord.fixture(kind: .text, preview: "a middle b then c", text: "a middle b then c", createdAt: Date())
        let second = ClipboardRecord.fixture(kind: .text, preview: "unrelated", text: "unrelated", createdAt: Date().addingTimeInterval(1))
        let database = PersistentDatabase(records: [PersistentClipboardRecord(record: first), PersistentClipboardRecord(record: second)])
        _ = try store.performMigration(from: database)
        let page = try store.fetchHistoryPage(HistoryQuery(query: "abc", limit: 10))
        expectEqual(page.totalCount, 1, "fuzzy search should retain subsequence matches")
        expectEqual(page.records.first?.id, first.id)

        let limits = ClipboardHistoryLimits(retentionDays: 0)
        let preview = try store.previewCleanup(for: limits)
        let concurrent = ClipboardRecord.fixture(kind: .text, preview: "later", text: "later", createdAt: Date().addingTimeInterval(2))
        _ = try store.upsertRecord(concurrent, limits: limits)
        let changedLimits = ClipboardHistoryLimits(retentionDays: 0, maximumRecordCount: 1)
        do {
            _ = try store.applyHistoryLimits(
                AppSettings(historyLimits: changedLimits),
                expectedRevision: preview.revision
            )
            expectTrue(false, "stale cleanup preview should be rejected")
        } catch HistoryCleanupError.stalePreview {
            // expected
        }
        expectEqual(
            try store.loadSettings().historyLimits,
            ClipboardHistoryLimits.default,
            "stale apply rolls back settings"
        )
    }

    /// 精确、连续和模糊命中按相关性分页，同级保留原有时间顺序。
    private static func historySearchRanksMatchesBeforeRecencyAndPages() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-search-ranking-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        let contents = [
            "搜索", " 搜 \n索\t", String(repeating: "前文", count: 130) + "搜索", "第二条搜索记录",
            "搜集资料再检索", "搜集新资料后检索", "完全无关"
        ]
        let records = contents.enumerated().map { index, text in
            ClipboardRecord.fixture(
                kind: .text, preview: String(text.prefix(240)), text: text,
                createdAt: .constant.addingTimeInterval(TimeInterval(index)),
                favoritedAt: .constant.addingTimeInterval(TimeInterval(index))
            )
        }
        _ = try store.performMigration(from: PersistentDatabase(
            records: records.map(PersistentClipboardRecord.init(record:))
        ))
        let chronological = Array(records.reversed())
        let expectedIDs = [1, 0, 3, 2, 5, 4].map { records[$0].id }
        expectEqual(FuzzySearch.filter(chronological, query: " 搜索\n").map(\.id), expectedIDs)
        expectEqual(FuzzySearch.filter(chronological, query: " \n\t").map(\.id), chronological.map(\.id))
        expectEqual(try store.fetchHistoryPage(HistoryQuery()).records.map(\.id), chronological.map(\.id))

        for favoritesOnly in [false, true] {
            var query = HistoryQuery(query: " 搜索\n", favoritesOnly: favoritesOnly, limit: 2)
            var pagedIDs: [UUID] = []
            repeat {
                let page = try store.fetchHistoryPage(query)
                expectEqual(page.totalCount, expectedIDs.count)
                expectEqual(page.hasMore, page.nextCursor != nil)
                pagedIDs.append(contentsOf: page.records.map(\.id))
                query.cursor = page.nextCursor
            } while query.cursor != nil
            expectEqual(pagedIDs, expectedIDs, "search pages must rank matches before recency")
        }
        let offsetPage = try store.fetchHistoryPage(HistoryQuery(query: "搜索", offset: 1, limit: 3))
        expectEqual(offsetPage.records.map(\.id), Array(expectedIDs.dropFirst().prefix(3)))
        expectTrue(try store.fetchHistoryPage(HistoryQuery(query: "不存在")).records.isEmpty)
    }

    /// 搜应用名时，内容命中排前，其后列出该应用复制的全部记录，分页不重不漏。
    private static func historySearchAppendsSourceApplicationMatchesAfterContent() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-search-source-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        let entries: [(text: String, source: String?)] = [
            ("会议纪要", "钉钉"), ("周报链接", "钉钉"), ("打开钉钉看通知", "Safari"),
            ("无关内容", "Safari"), ("钉钉", nil), ("另一条消息", "钉 钉"), ("钉住这颗钉子", "备忘录")
        ]
        let records = entries.enumerated().map { index, entry in
            var record = ClipboardRecord.fixture(
                kind: .text, preview: entry.text, text: entry.text,
                createdAt: .constant.addingTimeInterval(TimeInterval(index))
            )
            record.sourceApplicationName = entry.source
            return record
        }
        _ = try store.performMigration(from: PersistentDatabase(
            records: records.map(PersistentClipboardRecord.init(record:))
        ))
        let chronological = Array(records.reversed())
        // 完整命中、连续命中、模糊命中，然后是仅应用名命中的记录（时间倒序）。
        let expectedIDs = [4, 2, 6, 5, 1, 0].map { records[$0].id }
        expectEqual(FuzzySearch.filter(chronological, query: "钉钉").map(\.id), expectedIDs)

        var query = HistoryQuery(query: "钉钉", limit: 2)
        var pagedIDs: [UUID] = []
        repeat {
            let page = try store.fetchHistoryPage(query)
            expectEqual(page.totalCount, expectedIDs.count)
            pagedIDs.append(contentsOf: page.records.map(\.id))
            query.cursor = page.nextCursor
        } while query.cursor != nil
        expectEqual(pagedIDs, expectedIDs, "source application matches follow content matches")
        let offsetPage = try store.fetchHistoryPage(HistoryQuery(query: "钉钉", offset: 2, limit: 3))
        expectEqual(offsetPage.records.map(\.id), Array(expectedIDs.dropFirst(2).prefix(3)))
        // 应用名按连续包含匹配，不做子序列匹配。
        expectEqual(
            try store.fetchHistoryPage(HistoryQuery(query: "sfr")).records.map(\.id),
            [] as [UUID]
        )
        expectEqual(
            try store.fetchHistoryPage(HistoryQuery(query: "safari")).records.map(\.id),
            [3, 2].map { records[$0].id }
        )
    }

    private static func boundedWorkGateNeverExceedsCapacity() {
        let gate = BoundedWorkGate(capacity: 2, initiallyOpen: true)
        expectTrue(gate.tryAcquire())
        expectTrue(gate.tryAcquire())
        expectEqual(gate.inFlightCount, 2)
        expectFalse(gate.tryAcquire())
        expectEqual(gate.inFlightCount, 2)
        gate.release()
        expectTrue(gate.tryAcquire())
        expectEqual(gate.inFlightCount, 2)
        gate.close()
        expectFalse(gate.tryAcquire())
        gate.release()
        gate.release()
        expectEqual(gate.inFlightCount, 0)
    }

    /// 真实 v1 结构升级后，旧记录、收藏排序和分页均可往返保存。
    private static func favoritesMigratePersistAndKeepStablePaging() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PastePlus-favorites-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite3")
        var legacy: OpaquePointer?
        expectEqual(sqlite3_open(url.path, &legacy), SQLITE_OK)
        let schema = """
        CREATE TABLE clipboard_records (id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT, image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL, created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0, image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '');
        INSERT INTO clipboard_records(id,kind,preview,text,content_hash,created_at) VALUES('11111111-1111-1111-1111-111111111111','text','legacy','legacy','legacy',1);
        PRAGMA user_version = 1;
        """
        expectEqual(sqlite3_exec(legacy, schema, nil, nil, nil), SQLITE_OK)
        sqlite3_close(legacy)
        let store = SQLiteDatabaseStore(databaseURL: url)
        try store.open()
        let oldRecord = try store.fetchHistoryPage(HistoryQuery()).records[0]
        expectEqual(oldRecord.text, "legacy")
        expectFalse(oldRecord.isFavorite)

        let limits = ClipboardHistoryLimits(retentionDays: 0)
        var favorites: [ClipboardRecord] = []
        for index in 0..<7 {
            let record = ClipboardRecord.fixture(
                id: UUID(uuidString: "22222222-2222-2222-2222-22222222222\(index)")!,
                kind: .text, preview: "a \(index) b \(index) c", text: "a \(index) b \(index) c",
                createdAt: .constant.addingTimeInterval(TimeInterval(100 - index))
            )
            _ = try store.upsertRecord(record, limits: limits)
            // 相邻两条使用同一收藏时间，验证 ID 决胜的分页边界。
            try store.setFavorite(id: record.id, date: .constant.addingTimeInterval(TimeInterval(index / 2)))
            favorites.append(record)
        }
        let expectedIDs = favorites.reversed().map(\.id)
        let firstPage = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 2))
        expectEqual(firstPage.records.map(\.id), Array(expectedIDs.prefix(2)))
        try store.updateLastUsed(id: favorites[0].id, date: Date())
        var duplicate = favorites[3]
        duplicate.id = UUID()
        duplicate.createdAt = Date()
        _ = try store.upsertRecord(duplicate, limits: limits)

        var pagedIDs = firstPage.records.map(\.id)
        var cursor = firstPage.nextCursor
        while let next = cursor {
            let page = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 2, cursor: next))
            pagedIDs.append(contentsOf: page.records.map(\.id))
            cursor = page.nextCursor
        }
        expectEqual(pagedIDs, expectedIDs)
        expectEqual(try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 5)).records.map(\.id), Array(expectedIDs.prefix(5)))
        let searched = try store.fetchHistoryPage(HistoryQuery(query: "abc", favoritesOnly: true, limit: 2))
        expectEqual(searched.totalCount, 7)
        expectEqual(searched.records.map(\.id), Array(expectedIDs.prefix(2)))
        let searchedNext = try store.fetchHistoryPage(HistoryQuery(query: "abc", favoritesOnly: true, limit: 2, cursor: searched.nextCursor))
        expectEqual(searchedNext.records.map(\.id), Array(expectedIDs.dropFirst(2).prefix(2)))
        store.close()
        try store.open()
        let restored = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 20))
        expectEqual(restored.records.map(\.id), expectedIDs)
        expectEqual(restored.records.first(where: { $0.id == favorites[3].id })?.favoritedAt, .constant.addingTimeInterval(1))
        expectEqual(try store.fetchUsage().recordCount, 8)

        // 收藏状态也必须经过 JSON 回退模型往返保存。
        let encoded = try JSONEncoder().encode(PersistentClipboardRecord(record: restored.records[0]))
        let decoded = try JSONDecoder().decode(PersistentClipboardRecord.self, from: encoded).domainRecord
        expectEqual(decoded, restored.records[0])
        var fallback = restored.records
        let originalDate = fallback[0].favoritedAt
        var recopy = fallback[0]
        recopy.favoritedAt = nil
        _ = ClipboardHistoryBudget.upsert(recopy, in: &fallback, maximumRecordCount: 1, maximumTotalTextBytes: 1)
        expectEqual(fallback.count, 7)
        expectEqual(fallback[0].favoritedAt, originalDate)

        try store.setFavorite(id: favorites[6].id, date: nil)
        expectEqual(try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true)).totalCount, 6)
        expectEqual(try store.fetchUsage().recordCount, 8, "取消收藏保留原记录")
        try store.deleteRecord(id: favorites[5].id)
        expectEqual(try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true)).totalCount, 5)
        store.close()
    }

    /// 收藏豁免过期、条数和容量限制，共享图片不因普通引用被清理而删除。
    /// 清空历史默认保留收藏和收藏仍引用的图片；勾选后连同收藏一起删除。
    private static func clearHistoryKeepsFavoritesAndTheirImages() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PastePlus-clear-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = (0..<2).map { directory.appendingPathComponent("image-\($0).png") }
        for url in paths { FileManager.default.createFile(atPath: url.path, contents: Data([1, 2, 3])) }
        let now = Date()
        let favorite = ClipboardRecord.fixture(kind: .image, preview: "favorite", imagePath: paths[0].path, createdAt: now, favoritedAt: now)
        let shared = ClipboardRecord.fixture(kind: .image, preview: "shared", imagePath: paths[0].path, createdAt: now.addingTimeInterval(-1))
        let plain = ClipboardRecord.fixture(kind: .image, preview: "plain", imagePath: paths[1].path, createdAt: now.addingTimeInterval(-2))
        let text = ClipboardRecord.fixture(kind: .text, preview: "text", createdAt: now.addingTimeInterval(-3))
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("history.sqlite3"), imageDirectory: directory)
        try store.open()
        defer { store.close() }
        _ = try store.performMigration(from: PersistentDatabase(
            records: [favorite, shared, plain, text].map(PersistentClipboardRecord.init(record:))
        ))

        expectEqual(try store.deleteRecords(HistoryDeletion(kind: .text, includingFavorites: false)), 1, "只删除文本分类")
        expectEqual(try store.fetchHistoryPage(HistoryQuery()).totalCount, 3)
        expectEqual(try store.deleteRecords(HistoryDeletion(kind: .image, includingFavorites: false)), 2, "图片分类保留收藏")
        expectTrue(FileManager.default.fileExists(atPath: paths[0].path), "收藏仍引用的图片不能删除")
        expectEqual(try store.deleteRecords(HistoryDeletion(favoritesOnly: true, includingFavorites: true)), 1, "收藏分类只删除收藏")
        expectFalse(FileManager.default.fileExists(atPath: paths[0].path))
        _ = try store.performMigration(from: PersistentDatabase(
            records: [favorite, shared, plain, text].map(PersistentClipboardRecord.init(record:))
        ))
        for url in paths { FileManager.default.createFile(atPath: url.path, contents: Data([1, 2, 3])) }

        expectEqual(try store.deleteAllRecords(includingFavorites: false), 3)
        expectEqual(try store.fetchHistoryPage(HistoryQuery()).records.map(\.id), [favorite.id])
        expectTrue(FileManager.default.fileExists(atPath: paths[0].path), "收藏仍引用的图片不能删除")
        expectFalse(FileManager.default.fileExists(atPath: paths[1].path), "只被普通历史引用的图片应删除")

        expectEqual(try store.deleteAllRecords(includingFavorites: true), 1)
        expectEqual(try store.fetchHistoryPage(HistoryQuery()).totalCount, 0)
        expectFalse(FileManager.default.fileExists(atPath: paths[0].path))
        expectEqual(try store.deleteAllRecords(includingFavorites: true), 0)
    }

    private static func favoritesSurviveCleanupAndProtectSharedImages() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PastePlus-favorite-budget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes: UInt64 = 400 * 1024 * 1024
        let paths = (0..<3).map { directory.appendingPathComponent("image-\($0).png") }
        for url in paths {
            FileManager.default.createFile(atPath: url.path, contents: Data())
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: bytes)
            try handle.close()
        }
        let now = Date()
        let favorite = ClipboardRecord.fixture(kind: .image, preview: "favorite", imagePath: paths[0].path, createdAt: now.addingTimeInterval(-100 * 86_400), favoritedAt: now)
        let shared = ClipboardRecord.fixture(kind: .image, preview: "shared", imagePath: paths[0].path, createdAt: now.addingTimeInterval(-3 * 86_400))
        let recent = ClipboardRecord.fixture(kind: .image, preview: "recent", imagePath: paths[1].path, createdAt: now)
        let newest = ClipboardRecord.fixture(kind: .image, preview: "newest", imagePath: paths[2].path, createdAt: now.addingTimeInterval(1))
        let records = [favorite, shared, recent, newest]
        let settings = [
            ClipboardHistoryLimits(retentionDays: 1, maximumImageDiskBytes: 4 * 1024 * 1024 * 1024),
            ClipboardHistoryLimits(retentionDays: 0, maximumRecordCount: 2, maximumImageDiskBytes: 4 * 1024 * 1024 * 1024),
            ClipboardHistoryLimits(retentionDays: 0)
        ]
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("history.sqlite3"), imageDirectory: directory)
        try store.open()
        for limits in settings {
            _ = try store.performMigration(from: PersistentDatabase(records: records.map(PersistentClipboardRecord.init(record:))))
            let preview = try store.previewCleanup(for: limits)
            expectEqual(preview.recordCount, 1)
            expectEqual(preview.imageBytes, 0, "收藏仍引用该图片，实际释放应为零")
            let cleanup = try store.enforceBudgets(limits: limits)
            expectEqual(cleanup.recordCount, preview.recordCount)
            expectEqual(cleanup.imageBytes, preview.imageBytes)
            expectTrue(FileManager.default.fileExists(atPath: paths[0].path))
            expectEqual(try store.fetchUsage().imageBytes, Int64(bytes * 3), "实际统计包含收藏")
            expectEqual(try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true)).records.map(\.id), [favorite.id])
            var jsonRecords = records
            let jsonPreview = ClipboardHistoryBudget.cleanupPreview(records: records, limits: limits)
            let removed = ClipboardHistoryBudget.trim(&jsonRecords, limits: limits)
            expectEqual(removed.map(\.id), [shared.id])
            expectEqual(jsonPreview.recordCount, 1)
            expectEqual(jsonPreview.imageBytes, 0)
            expectTrue(jsonRecords.contains(where: { $0.id == favorite.id }))
        }
        // 取消收藏后恢复普通历史规则，后续清理才会移除旧内容。
        try store.setFavorite(id: favorite.id, date: nil)
        let cleanup = try store.enforceBudgets(limits: settings[0])
        expectEqual(cleanup.recordCount, 1)
        expectFalse(FileManager.default.fileExists(atPath: paths[0].path))
        store.close()

        var expiryStore = InMemoryClipboardStore(records: [favorite, shared])
        expectTrue(RetentionCleaner.cleanup(store: &expiryStore, retentionDays: 1, now: now).isEmpty)
        expectEqual(expiryStore.records.map(\.id), [favorite.id])
        let favoriteText = ClipboardRecord.fixture(kind: .text, preview: "saved", text: String(repeating: "x", count: 50), createdAt: .constant, favoritedAt: now)
        let oldText = ClipboardRecord.fixture(kind: .text, preview: "old", text: "1234", createdAt: now)
        let newText = ClipboardRecord.fixture(kind: .text, preview: "new", text: "123", createdAt: now.addingTimeInterval(1))
        var texts = [newText, oldText, favoriteText]
        expectTrue(ClipboardHistoryBudget.trim(&texts, maximumRecordCount: 2, maximumTotalTextBytes: 7).isEmpty)
        expectEqual(ClipboardHistoryBudget.trim(&texts, maximumRecordCount: 2, maximumTotalTextBytes: 3).map(\.id), [oldText.id])
        expectTrue(texts.contains(where: { $0.id == favoriteText.id }))
    }

    /// 收藏默认不占全局组合，保存及冲突处理沿用已有槽位策略。
    private static func favoriteHotKeysDefaultPersistAndResolveConflicts() throws {
        let defaults = try JSONDecoder().decode(PersistentSettings.self, from: Data("{}".utf8)).domainSettings
        expectEqual(defaults.favoriteHotKey, HotKey(keyCode: 2, modifierFlags: 0x0010_0000))
        expectEqual(Array(defaults.quickActions[5..<10]).map(\.hotKey), Array(repeating: .unset, count: 5))
        let key = HotKey(keyCode: 18, modifierFlags: 0x0004_0000 | 0x0008_0000)
        let custom = AppSettings(quickActions: QuickActionBinding.migrating(history: HotKey.historyItemDefaults, favorites: [key]), favoriteHotKey: .unset)
        let restored = try JSONDecoder().decode(PersistentSettings.self, from: JSONEncoder().encode(PersistentSettings(settings: custom))).domainSettings
        expectEqual(restored.favoriteHotKey, .unset)
        expectEqual(Array(restored.quickActions[5..<10]).map(\.hotKey), [key, .unset, .unset, .unset, .unset])
        expectTrue(AppSettingsChange(previous: defaults, next: restored).hotKeysChanged)
        let set = HotKeyAssignmentSet.from(settings: defaults)
        let protected = HotKeyAssignmentPolicy.assign(set.screenshot, to: .quickAction(set.quickActions[5].id), in: set)
        expectTrue(protected.rejected)
        let assigned = HotKeyAssignmentPolicy.assign(set.quickActions[0].hotKey, to: .quickAction(set.quickActions[5].id), in: set)
        expectEqual(assigned.cleared, [.quickAction(set.quickActions[0].id)])
        expectEqual(assigned.set.quickActions[0].hotKey, .unset)
        let contextual = HotKeyAssignmentPolicy.assign(assigned.set.quickActions[5].hotKey, to: .favorite, in: assigned.set)
        expectEqual(contextual.cleared, [.quickAction(set.quickActions[5].id)])
        var legacy = set
        legacy.quickActions[0].hotKey = .favoriteDefault
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(legacy)
        expectEqual(sanitized.set.quickActions[0].hotKey, .favoriteDefault)
        expectEqual(sanitized.set.favorite, .unset, "升级应保留用户已有快捷键")
    }

    /// 旧直贴配置无损迁移，空列表及用户规则优先于旧字段。
    private static func quickActionsMigrateAndPersist() throws {
        let defaults = try JSONDecoder().decode(PersistentSettings.self, from: Data("{}".utf8)).domainSettings
        expectEqual(defaults.quickActions, QuickActionBinding.defaults)
        expectEqual(defaults.quickActions.count, 15)
        expectEqual(Set(defaults.quickActions.map(\.id)).count, 15)
        expectTrue(defaults.quickActions.suffix(5).allSatisfy { $0.action == .pin && $0.source == .all && !$0.hotKey.isAssigned })

        let key = HotKey(keyCode: 30, modifierFlags: 0x0004_0000)
        let legacyData = try JSONSerialization.data(withJSONObject: [
            "historyItemHotKeys": [["keyCode": UInt32.max, "modifierFlags": 0]],
            "favoriteItemHotKeys": [["keyCode": key.keyCode, "modifierFlags": key.modifierFlags]]
        ])
        let migrated = try JSONDecoder().decode(PersistentSettings.self, from: legacyData).domainSettings
        expectEqual(migrated.quickActions[0].hotKey, .unset, "主动清空的旧快捷键不能恢复默认")
        expectEqual(Array(migrated.quickActions[1..<5]).map(\.hotKey), Array(HotKey.historyItemDefaults.dropFirst()))
        expectEqual(migrated.quickActions[5].hotKey, key)

        let unbound = QuickActionBinding(source: .favorites, position: 3)
        let active = QuickActionBinding(source: .favorites, position: 3, hotKey: key)
        let download = QuickActionBinding(action: .download, source: .text, position: 5)
        let send = QuickActionBinding(action: .sendToDevice, source: .image, position: 2, deviceID: "0123456789abcdef")
        let custom = AppSettings(quickActions: [unbound, active, download, send])
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: custom))
        let restored = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectEqual(restored.domainSettings.quickActions, custom.quickActions)
        expectEqual(restored.historyItemHotKeys, Array(repeating: .unset, count: 5))
        expectEqual(restored.favoriteItemHotKeys, [.unset, .unset, key, .unset, .unset])
        expectEqual(QuickActionBinding.pasteHotKey(source: .favorites, position: 3, in: custom.quickActions), key)
        let empty = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"quickActions":[]}"#.utf8))
        expectTrue(empty.domainSettings.quickActions.isEmpty)
        let emptyRoundTrip = try JSONDecoder().decode(PersistentSettings.self, from: JSONEncoder().encode(empty))
        expectTrue(emptyRoundTrip.domainSettings.quickActions.isEmpty)

        for mutation in ["action", "source", "position"] {
            var changed = custom
            switch mutation {
            case "action": changed.quickActions[0].action = .pin
            case "source": changed.quickActions[0].source = .image
            default: changed.quickActions[0].position = 4
            }
            expectTrue(AppSettingsChange(previous: custom, next: changed).hotKeysChanged)
        }
        var set = HotKeyAssignmentSet.from(settings: custom)
        let cleared = HotKeyAssignmentPolicy.assign(.unset, to: .quickAction(active.id), in: set)
        expectFalse(cleared.set.hotKey(for: .quickAction(active.id)).isAssigned)
        expectTrue(cleared.cleared.isEmpty)
        set.quickActions.removeAll { $0.id == unbound.id }
        expectEqual(set.hotKey(for: .quickAction(active.id)), key, "删除前项后 ID 绑定不变")
        set.quickActions.removeAll { $0.id == active.id }
        expectFalse(set.allSlots.contains(.quickAction(active.id)))
        let pin = QuickActionBinding(action: .pin, source: .image)
        set.quickActions.append(pin)
        let pinConflict = HotKeyAssignmentPolicy.assign(set.screenshot, to: .quickAction(pin.id), in: set)
        expectTrue(pinConflict.rejected)
        let downloadConflict = HotKeyAssignmentPolicy.assign(set.copy, to: .quickAction(download.id), in: set)
        expectEqual(downloadConflict.cleared, [.copy])
        expectEqual(downloadConflict.set.hotKey(for: .quickAction(download.id)), set.copy)

        let duplicate = PersistentSettings(settings: AppSettings(quickActions: [active, active]))
        do {
            _ = try JSONDecoder().decode(PersistentSettings.self, from: JSONEncoder().encode(duplicate))
            expectTrue(false, "重复规则 ID 应拒绝加载")
        } catch is DecodingError {}
        for position in [0, 6] {
            let invalid = QuickActionBinding(position: position)
            do {
                _ = try JSONDecoder().decode(QuickActionBinding.self, from: JSONEncoder().encode(invalid))
                expectTrue(false, "非法序号应拒绝加载")
            } catch is DecodingError {}
        }
    }

    /// 所有动作按来源从完整数据库取第 N 项，文本包含链接。
    private static func quickActionsQueryCompleteHistoryBySource() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PastePlus-quick-query-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("history.sqlite3"), imageDirectory: directory)
        try store.open()
        defer { store.close() }
        let customSettings = AppSettings(quickActions: [QuickActionBinding(action: .download, source: .image, position: 5)])
        try store.saveSettings(customSettings)
        expectEqual(try store.loadSettings().quickActions, customSettings.quickActions)
        let records = (0..<18).map { index in
            ClipboardRecord.fixture(
                kind: [.text, .link, .image][index % 3],
                preview: "record-\(index)",
                text: "record-\(index)",
                createdAt: Date.constant.addingTimeInterval(Double(index)),
                favoritedAt: index < 6 ? Date.constant.addingTimeInterval(Double(100 - index)) : nil
            )
        }
        _ = try store.performMigration(from: PersistentDatabase(records: records.map(PersistentClipboardRecord.init(record:))))
        for source in QuickActionSource.allCases {
            let expected: [ClipboardRecord]
            switch source {
            case .all: expected = Array(records.reversed())
            case .text: expected = records.reversed().filter { $0.kind == .text || $0.kind == .link }
            case .image: expected = records.reversed().filter { $0.kind == .image }
            case .favorites: expected = Array(records.prefix(6))
            }
            for action in QuickAction.allCases {
                for position in [1, 5] {
                    let binding = QuickActionBinding(action: action, source: source, position: position)
                    expectEqual(binding.historyQuery.offset, position - 1)
                    expectEqual(binding.historyQuery.limit, 1)
                    expectEqual(try store.fetchHistoryPage(binding.historyQuery).records.map(\.id), [expected[position - 1].id])
                }
            }
        }
        try store.updateLastUsed(id: records[0].id, date: Date.constant.addingTimeInterval(1_000))
        let favorites = QuickActionBinding(source: .favorites, position: 5)
        expectEqual(try store.fetchHistoryPage(favorites.historyQuery).records.first?.id, records[4].id, "粘贴不影响收藏顺序")
        for record in records where record.kind == .image { try store.deleteRecord(id: record.id) }
        expectTrue(try store.fetchHistoryPage(QuickActionBinding(source: .image, position: 5).historyQuery).records.isEmpty)
    }

    /// 下载保留原始文件及完整文本，冲突避让且失败不留下临时文件。
    private static func quickActionDownloadsPreserveContentAndAvoidOverwrites() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-quick-download-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        let downloads = directory.appendingPathComponent("Downloads")
        let source = directory.appendingPathComponent("original.PNG")
        let bytes = Data([0, 1, 2, 3, 255])
        try bytes.write(to: source)
        let image = ClipboardRecord.fixture(kind: .image, preview: "image", imagePath: source.path, createdAt: .constant)
        let first = try ClipboardRecordExport.save(image, to: downloads)
        let second = try ClipboardRecordExport.save(image, to: downloads)
        expectEqual(first.pathExtension, "PNG")
        expectEqual(second.lastPathComponent, "PastePlus-\(image.id.uuidString)-1.PNG")
        expectEqual(try Data(contentsOf: first), bytes)
        expectEqual(try Data(contentsOf: second), bytes)
        expectEqual(try Data(contentsOf: source), bytes)

        let text = ClipboardRecord.fixture(kind: .text, preview: "short", text: "完整内容\nsecond line\n", createdAt: .constant)
        let existing = downloads.appendingPathComponent("PastePlus-\(text.id.uuidString).txt")
        try Data("existing".utf8).write(to: existing)
        let exportedText = try ClipboardRecordExport.save(text, to: downloads)
        expectEqual(try String(contentsOf: exportedText, encoding: .utf8), text.text)
        expectEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        for content in ["原始链接文本", nil] {
            let link = ClipboardRecord.fixture(kind: .link, preview: "preview", text: content, urlString: "https://example.com", createdAt: .constant)
            let url = try ClipboardRecordExport.save(link, to: downloads)
            expectEqual(try String(contentsOf: url, encoding: .utf8), content ?? link.urlString)
        }
        let beforeFailure = try fileManager.contentsOfDirectory(atPath: downloads.path).sorted()
        try fileManager.removeItem(at: source)
        do {
            _ = try ClipboardRecordExport.save(image, to: downloads)
            expectTrue(false, "源文件不存在应返回失败")
        } catch is CocoaError {}
        expectEqual(try fileManager.contentsOfDirectory(atPath: downloads.path).sorted(), beforeFailure)
        let blocked = directory.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        do {
            _ = try ClipboardRecordExport.save(text, to: blocked)
            expectTrue(false, "目标位置不是目录应返回失败")
        } catch is CocoaError {}
        expectFalse(try fileManager.contentsOfDirectory(atPath: downloads.path).contains { $0.hasPrefix(".PastePlus-") })
    }

    private static func retentionCleanupDeletesExpiredRecordsAndImageFiles() throws {
        var store = InMemoryClipboardStore(records: [
            ClipboardRecord.fixture(
                kind: .image,
                preview: "old image",
                imagePath: "/tmp/old.png",
                createdAt: .constant.addingTimeInterval(-31 * 24 * 60 * 60)
            ),
            ClipboardRecord.fixture(
                kind: .text,
                preview: "new text",
                text: "new text",
                createdAt: .constant
            )
        ])

        let deletedImages = RetentionCleaner.cleanup(
            store: &store,
            retentionDays: 30,
            now: .constant
        )

        expectEqual(store.records.map(\.preview), ["new text"])
        expectEqual(deletedImages, ["/tmp/old.png"])
    }

    private static func todoConversionPreservesMetadata() throws {
        let source = ClipboardRecord.fixture(
            kind: .link,
            preview: "https://example.com/bug/1",
            text: "https://example.com/bug/1",
            urlString: "https://example.com/bug/1",
            createdAt: .constant
        )

        let todo = TodoFactory.todo(
            from: source,
            categoryPath: "Project A / bug",
            externalLink: URL(string: "https://example.com/bug/1"),
            dueDate: .constant,
            priority: .high
        )

        expectEqual(todo.title, "https://example.com/bug/1")
        expectEqual(todo.sourceRecordID, source.id)
        expectEqual(todo.categoryPath, "Project A / bug")
        expectEqual(todo.externalLinkString, "https://example.com/bug/1")
        expectEqual(todo.dueDate, .constant)
        expectEqual(todo.priority, .high)
    }

    private static func todoConversionUsesEditedTitle() throws {
        let source = ClipboardRecord.fixture(
            kind: .text,
            preview: "original clipboard text",
            text: "original clipboard text",
            createdAt: .constant
        )

        let todo = TodoFactory.todo(
            from: source,
            title: "  edited todo title  ",
            categoryPath: "Inbox",
            externalLink: nil,
            dueDate: nil,
            priority: .normal
        )

        expectEqual(todo.title, "edited todo title")
        expectEqual(todo.detail, "original clipboard text")
    }

    private static func todoTitleRenameTrimsInputAndRejectsEmptyTitle() {
        var todo = TodoItem(title: "Original", categoryPath: "Inbox", createdAt: .constant)

        expectTrue(todo.rename(to: "  Updated title  "))
        expectEqual(todo.title, "Updated title")
        expectFalse(todo.rename(to: "   "))
        expectEqual(todo.title, "Updated title")
    }

    private static func standaloneTodoDefaultsAreNormalized() {
        let todo = TodoFactory.standaloneTodo(
            title: "  New task  ",
            categoryPath: "  Inbox /  Work ",
            dueDate: nil,
            priority: .normal,
            now: .constant
        )

        expectEqual(todo?.title, "New task")
        expectEqual(todo?.categoryPath, "Inbox / Work")
        expectNil(todo?.dueDate)
        expectNil(TodoFactory.standaloneTodo(
            title: "   ",
            categoryPath: "Inbox",
            dueDate: nil,
            priority: .normal
        ))
    }

    private static func todoFiltersAndSortsByCompletionAndDueDate() {
        let dueSoon = TodoItem(title: "Soon", categoryPath: "Inbox", dueDate: .constant.addingTimeInterval(3600), createdAt: .constant)
        let undated = TodoItem(title: "Undated", categoryPath: "Inbox", createdAt: .constant.addingTimeInterval(10))
        let completed = TodoItem(title: "Done", isCompleted: true, categoryPath: "Inbox", dueDate: .constant, createdAt: .constant)

        let all = TodoListPresentation.items([completed, undated, dueSoon], filter: .all, now: .constant)
        let incomplete = TodoListPresentation.items([completed, undated, dueSoon], filter: .incomplete, now: .constant)

        expectEqual(all.map(\.title), ["Soon", "Undated", "Done"])
        expectEqual(incomplete.map(\.title), ["Soon", "Undated"])
    }

    private static func todoDueStateDistinguishesOverdueAndToday() {
        let overdue = TodoItem(title: "Overdue", categoryPath: "Inbox", dueDate: .constant.addingTimeInterval(-86_400))
        let today = TodoItem(title: "Today", categoryPath: "Inbox", dueDate: .constant)

        expectEqual(overdue.dueState(now: .constant), .overdue)
        expectEqual(today.dueState(now: .constant), .today)
    }

    private static func qrCodeDefaultContentUsesTextAndLinksOnly() throws {
        let text = ClipboardRecord.fixture(
            kind: .text,
            preview: "hello",
            text: "hello",
            createdAt: .constant
        )
        let link = ClipboardRecord.fixture(
            kind: .link,
            preview: "https://example.com",
            text: "copied label",
            urlString: "https://example.com",
            createdAt: .constant
        )
        let image = ClipboardRecord.fixture(
            kind: .image,
            preview: "image",
            imagePath: "/tmp/image.png",
            createdAt: .constant
        )

        expectEqual(QRCodeFactory.defaultContent(from: text), "hello")
        expectEqual(QRCodeFactory.defaultContent(from: link), "https://example.com")
        expectNil(QRCodeFactory.defaultContent(from: image))
    }

    private static func qrCodeFileStoreWritesPNGAndMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlusCoreBehaviorTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let id = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let sourceID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        let record = try QRCodeFileStore.create(
            content: "https://example.com/ticket/123",
            sourceRecordID: sourceID,
            directory: directory,
            id: id,
            now: .constant
        )

        expectEqual(record.id, id)
        expectEqual(record.content, "https://example.com/ticket/123")
        expectEqual(record.sourceRecordID, sourceID)
        expectEqual(record.createdAt, .constant)
        expectEqual(record.imagePath, directory.appendingPathComponent("\(id.uuidString).png").path)

        let pngData = try Data(contentsOf: URL(fileURLWithPath: record.imagePath))
        expectEqual(Array(pngData.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        let clipboardImage = try ClipboardRecordFactory.record(
            from: .image(data: pngData, fileExtension: "png"),
            now: .constant
        )
        expectEqual(clipboardImage.kind, .image)
        let fileMode = try FileManager.default.attributesOfItem(
            atPath: record.imagePath
        )[.posixPermissions] as? NSNumber
        let directoryMode = try FileManager.default.attributesOfItem(
            atPath: directory.path
        )[.posixPermissions] as? NSNumber
        expectEqual(fileMode?.intValue ?? -1, 0o600)
        expectEqual(directoryMode?.intValue ?? -1, 0o700)
    }

    private static func persistentDatabaseDefaultsMissingQRCodes() throws {
        let data = #"{"records":[],"todos":[],"settings":{}}"#.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let database = try decoder.decode(PersistentDatabase.self, from: data)

        expectEqual(database.qrCodes, [])
    }

    private static func persistentClipboardRecordDefaultsMissingSourceApplication() throws {
        let data = #"{"records":[{"id":"11111111-1111-1111-1111-111111111111","kindRawValue":"text","preview":"hello","text":"hello","contentHash":"text:hello","createdAt":"2023-11-14T22:13:20Z"}],"todos":[],"settings":{}}"#.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let database = try decoder.decode(PersistentDatabase.self, from: data)
        let record = database.records[0].domainRecord

        expectNil(record.sourceApplicationName)
        expectNil(record.sourceApplicationBundleIdentifier)
        expectFalse(record.isFavorite)
    }

    private static func supportPathMigrationRewritesLegacyAbsoluteImagePaths() {
        let legacyImage = "/Users/me/Library/Application Support/ClipboardTodoMac/Images/abc.tiff"
        let modernImage = "/Users/me/Library/Application Support/PastePlus/Images/abc.tiff"
        let legacyQR = "/Users/me/Library/Application Support/ClipboardTodoMac/QRCodes/q.png"
        let modernQR = "/Users/me/Library/Application Support/PastePlus/QRCodes/q.png"
        let external = "/Users/me/Pictures/photo.png"
        let alreadyModern = "/Users/me/Library/Application Support/PastePlus/Images/new.png"

        expectEqual(SupportPathMigration.rewriteAbsolutePath(legacyImage), modernImage)
        expectEqual(SupportPathMigration.rewriteAbsolutePath(alreadyModern), alreadyModern)
        expectEqual(SupportPathMigration.rewriteAbsolutePath(external), external)

        let record = PersistentClipboardRecord(record: ClipboardRecord.fixture(
            kind: .image,
            preview: "img",
            imagePath: legacyImage,
            createdAt: .constant
        ))
        let qr = PersistentQRCodeRecord(record: QRCodeRecord(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            content: "x",
            imagePath: legacyQR,
            sourceRecordID: nil,
            createdAt: .constant
        ))
        var settings = PersistentSettings()
        settings.collageStyle.backgroundImagePath = legacyImage

        var database = PersistentDatabase(
            records: [record],
            qrCodes: [qr],
            settings: settings
        )
        // Keep a record that should stay untouched for the second pass.
        database.records.append(PersistentClipboardRecord(record: ClipboardRecord.fixture(
            kind: .image,
            preview: "new",
            imagePath: alreadyModern,
            createdAt: .constant
        )))

        expectTrue(SupportPathMigration.migrateStoredPaths(in: &database))
        expectEqual(database.records[0].imagePath, modernImage)
        expectEqual(database.records[1].imagePath, alreadyModern)
        expectEqual(database.qrCodes[0].imagePath, modernQR)
        expectEqual(database.settings.collageStyle.backgroundImagePath, modernImage)

        // Idempotent: second pass makes no further changes.
        expectFalse(SupportPathMigration.migrateStoredPaths(in: &database))
    }

    private static func screenRecordSettingsClampAndDecodeDefaults() {
        expectEqual(AppSettings().screenRecordSettings, .default)
        expectEqual(AppSettings().screenRecordSettings.exportFormat, .mp4)
        expectEqual(AppSettings().screenRecordSettings.quality, .high)
        expectTrue(AppSettings().screenRecordSettings.askOutputPathEveryTime)
        expectTrue(AppSettings().screenRecordSettings.countdownEnabled)
        expectEqual(ScreenRecordSettings.countdownSeconds, 3)
        // 声音默认关闭，且只对 MP4 生效。
        expectFalse(AppSettings().screenRecordSettings.recordSystemAudio)
        expectFalse(AppSettings().screenRecordSettings.recordMicrophone)
        let withSound = ScreenRecordSettings(recordSystemAudio: true, recordMicrophone: true)
        expectTrue(withSound.capturesSystemAudio)
        expectTrue(withSound.capturesMicrophone)
        var gifWithSound = withSound
        gifWithSound.exportFormat = .gif
        expectFalse(gifWithSound.capturesSystemAudio)
        expectFalse(gifWithSound.capturesMicrophone)
        if let roundTripped = try? JSONDecoder().decode(
            ScreenRecordSettings.self, from: JSONEncoder().encode(withSound)
        ) {
            expectEqual(roundTripped, withSound)
        } else {
            expectTrue(false, "record settings with sound must round-trip")
        }
        expectEqual(ScreenRecordQuality.high.mp4MaxEdge, 3840)
        expectEqual(ScreenRecordQuality.low.mp4MaxEdge, 1920)
        expectTrue(ScreenRecordQuality.high.averageBitrate(width: 1920, height: 1080) > ScreenRecordQuality.low.averageBitrate(width: 1920, height: 1080))
        expectEqual(ScreenRecordSettings.durationRange.upperBound, 1_800)
        expectEqual(ScreenRecordSettings.defaultDurationSeconds, 30)
        expectEqual(AppSettings().screenRecordSettings.durationSeconds, 30)
        expectEqual(ScreenRecordSettings.durationPresets, [5, 10, 15, 30, 60, 120])
        expectEqual(ScreenRecordSettings.clampDuration(0), 0)
        expectEqual(ScreenRecordSettings.clampDuration(0, format: .mp4), 0)
        expectEqual(ScreenRecordSettings.clampDuration(0, format: .gif), 30)
        expectEqual(ScreenRecordSettings.clampDuration(-10), 30)
        expectEqual(ScreenRecordSettings.clampDuration(.nan), 30)
        expectEqual(ScreenRecordSettings.clampDuration(99), 99)
        expectEqual(ScreenRecordSettings.clampDuration(121), 121)
        expectEqual(ScreenRecordSettings.clampDuration(1_801), 1_800)
        expectTrue(ScreenRecordSettings(durationSeconds: 0, exportFormat: .mp4).isUnlimited)
        expectEqual(ScreenRecordSettings(durationSeconds: 0, exportFormat: .gif).durationSeconds, 30)
        var switchedToGif = ScreenRecordSettings(durationSeconds: 0, exportFormat: .mp4)
        switchedToGif.exportFormat = .gif
        expectEqual(switchedToGif.durationSeconds, 30)
        expectFalse(switchedToGif.isUnlimited)
        expectEqual(ScreenRecordSettings.formatClock(3.8), "3s")
        expectEqual(ScreenRecordSettings.formatClock(65), "1:05")
        expectEqual(ScreenRecordSettings.formatElapsedClock(12), "00:12")
        expectEqual(ScreenRecordSettings.formatElapsedClock(65), "01:05")
        expectEqual(ScreenRecordSettings.formatElapsedClock(3_665), "1:01:05")
        expectEqual(ScreenRecordSettings.clampFPS(12), 10)
        expectEqual(ScreenRecordSettings.clampFPS(15), 15)
        expectEqual(ScreenRecordSettings.clampFPS(28), 30)
        expectEqual(ScreenRecordSettings.clampFPS(60), 60)
        expectEqual(ScreenRecordSettings.clampFPS(120), 60)
        expectEqual(ScreenRecordSettings(framesPerSecond: 60).gifExportFPS, 15)
        expectEqual(
            ScreenRecordQuality.high.averageBitrate(width: 1920, height: 1080, framesPerSecond: 60),
            ScreenRecordQuality.high.averageBitrate(width: 1920, height: 1080) * 3 / 2
        )
        expectEqual(
            ScreenRecordQuality.high.averageBitrate(width: 1920, height: 1080, framesPerSecond: 24),
            ScreenRecordQuality.high.averageBitrate(width: 1920, height: 1080)
        )
        let mp4At60 = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 10, framesPerSecond: 60, format: .mp4, quality: .high,
            pointWidth: 960, pointHeight: 540, backingScale: 2
        )
        let mp4At30 = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 10, framesPerSecond: 30, format: .mp4, quality: .high,
            pointWidth: 960, pointHeight: 540, backingScale: 2
        )
        expectTrue(mp4At60.bytes > mp4At30.bytes, "60 fps MP4 should estimate larger files")
        expectEqual(ScreenRecordSettings(durationSeconds: 5, framesPerSecond: 15).estimatedFrameCount, 75)
        expectEqual(ScreenRecordStorageEstimate.formatBytes(240 * 1024 * 1024), "240 MB")
        expectEqual(ScreenRecordStorageEstimate.formatBytes(Int64((1.2 * 1024 * 1024 * 1024).rounded())), "1.2 GB")
        let gifFive = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 5,
            framesPerSecond: 15,
            format: .gif,
            quality: .high,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        let gifSixty = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 60,
            framesPerSecond: 15,
            format: .gif,
            quality: .high,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        expectTrue(gifFive.isGIFTemp)
        expectTrue(gifSixty.bytes > gifFive.bytes)
        let gifLong = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 120,
            framesPerSecond: 15,
            format: .gif,
            quality: .high,
            pointWidth: 800,
            pointHeight: 800,
            backingScale: 1
        )
        expectTrue(gifLong.isLarge, "120s GIF at GIF max edge should exceed 1 GB temp")
        let mp4High = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 30,
            framesPerSecond: 30,
            format: .mp4,
            quality: .high,
            pointWidth: 1920,
            pointHeight: 1080,
            backingScale: 1
        )
        let mp4Low = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 30,
            framesPerSecond: 30,
            format: .mp4,
            quality: .low,
            pointWidth: 1920,
            pointHeight: 1080,
            backingScale: 1
        )
        expectFalse(mp4High.isGIFTemp)
        expectTrue(mp4High.bytes > mp4Low.bytes)
        let gifSameRegion = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 30,
            framesPerSecond: 15,
            format: .gif,
            quality: .high,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        let mp4SameRegion = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 30,
            framesPerSecond: 15,
            format: .mp4,
            quality: .high,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        expectTrue(
            gifSameRegion.bytes > mp4SameRegion.bytes,
            "GIF temp frames are uncompressed, so they outsize compressed MP4"
        )
        let customLong = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 200,
            framesPerSecond: 15,
            format: .mp4,
            quality: .low,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        let twoMinutes = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 120,
            framesPerSecond: 15,
            format: .mp4,
            quality: .low,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        expectTrue(customLong.bytes > twoMinutes.bytes, "custom duration above 120s is estimated")
        expectEqual(customLong.caption, "约占用 \(customLong.byteLabel)")
        let unlimitedMP4Estimate = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 0,
            framesPerSecond: 30,
            format: .mp4,
            quality: .high,
            pointWidth: 1920,
            pointHeight: 1080,
            backingScale: 1
        )
        expectTrue(unlimitedMP4Estimate.isUnlimitedRate)
        expectTrue(unlimitedMP4Estimate.bytes > 0)
        expectEqual(unlimitedMP4Estimate.caption, "约 \(unlimitedMP4Estimate.byteLabel) / 分钟（手动停止）")
        let gifZeroEstimate = ScreenRecordStorageEstimate.estimate(
            durationSeconds: 0,
            framesPerSecond: 15,
            format: .gif,
            quality: .high,
            pointWidth: 800,
            pointHeight: 450,
            backingScale: 1
        )
        expectFalse(gifZeroEstimate.isUnlimitedRate)
        expectEqual(gifZeroEstimate.bytes, gifSameRegion.bytes)
        expectEqual(ScreenRecordSettings(framesPerSecond: 30).gifExportFPS, 15)
        expectFalse(ScreenRecordSettings(askOutputPathEveryTime: false).askOutputPathEveryTime)
        expectTrue(ScreenRecordSettings(askOutputPathEveryTime: false).canAutoSaveWithoutPrompt)

        let data = #"{"records":[],"todos":[],"settings":{}}"#.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let database = try decoder.decode(PersistentDatabase.self, from: data)
            expectEqual(database.settings.screenRecordSettings, .default)
            expectEqual(database.settings.domainSettings.screenRecordSettings.durationSeconds, 30)
            let mp4Unlimited = try decoder.decode(
                ScreenRecordSettings.self,
                from: #"{"durationSeconds":0,"exportFormat":"mp4"}"#.data(using: .utf8)!
            )
            expectEqual(mp4Unlimited.durationSeconds, 0)
            expectTrue(mp4Unlimited.isUnlimited)
            let gifZero = try decoder.decode(
                ScreenRecordSettings.self,
                from: #"{"durationSeconds":0,"exportFormat":"gif"}"#.data(using: .utf8)!
            )
            expectEqual(gifZero.durationSeconds, 30)
            let negativeDuration = try decoder.decode(
                ScreenRecordSettings.self,
                from: #"{"durationSeconds":-12}"#.data(using: .utf8)!
            )
            expectEqual(negativeDuration.durationSeconds, 30)
            let clampedHighDuration = try decoder.decode(
                ScreenRecordSettings.self,
                from: #"{"durationSeconds":3600}"#.data(using: .utf8)!
            )
            expectEqual(clampedHighDuration.durationSeconds, 1_800)
        } catch {
            expectTrue(false, "PersistentSettings should decode without screenRecordSettings")
        }

        let fit = ScreenRecordExportScale.fit(width: 4000, height: 2000, maxEdge: 800)
        expectEqual(fit.width, 800)
        expectEqual(fit.height, 400)
    }

    private static func autoZoomTelemetry(
        duration: TimeInterval = 10,
        width: Double = 1440,
        height: Double = 900,
        events: [ScreenRecordInputEvent],
        cursor: [ScreenRecordCursorSample] = []
    ) -> ScreenRecordTelemetry {
        ScreenRecordTelemetry(
            cursor: cursor,
            events: events,
            duration: duration,
            selectionWidth: width,
            selectionHeight: height
        )
    }

    private static func autoZoomClick(_ time: TimeInterval, _ x: Double, _ y: Double) -> [ScreenRecordInputEvent] {
        [
            ScreenRecordInputEvent(time: time, kind: .mouseDown, x: x, y: y, button: .left),
            ScreenRecordInputEvent(time: time + 0.08, kind: .mouseUp, x: x, y: y, button: .left)
        ]
    }

    private static func screenRecordAutoZoomSettingsDecodeDefaults() {
        let defaults = ScreenRecordSettings.default
        expectFalse(defaults.autoZoomEnabled)
        expectEqual(defaults.autoZoomIntensity, .standard)
        expectFalse(defaults.autoZoomTipDismissed)
        expectEqual(defaults.autoZoomSensitivity, .standard)
        expectEqual(ScreenRecordAutoZoomSensitivity.standard.tuning, ScreenRecordAutoZoom.Tuning.default)
        expectTrue(
            ScreenRecordAutoZoomSensitivity.high.tuning.hold
                < ScreenRecordAutoZoomSensitivity.standard.tuning.hold
                && ScreenRecordAutoZoomSensitivity.standard.tuning.hold
                < ScreenRecordAutoZoomSensitivity.low.tuning.hold,
            "higher sensitivity should release the camera sooner"
        )
        expectEqual(ScreenRecordAutoZoomIntensity.light.maxScale, 1.5)
        expectEqual(ScreenRecordAutoZoomIntensity.strong.maxScale, 2.2)

        do {
            let legacy = try JSONDecoder().decode(
                ScreenRecordSettings.self,
                from: #"{"durationSeconds":10,"quality":"low"}"#.data(using: .utf8)!
            )
            expectFalse(legacy.autoZoomEnabled)
            expectEqual(legacy.autoZoomIntensity, .standard)
            expectEqual(legacy.autoZoomSensitivity, .standard)
            expectEqual(legacy.quality, .low)

            let custom = ScreenRecordSettings(
                autoZoomEnabled: true,
                autoZoomIntensity: .strong,
                autoZoomSensitivity: .high,
                autoZoomTipDismissed: true
            )
            let roundTrip = try JSONDecoder().decode(
                ScreenRecordSettings.self,
                from: try JSONEncoder().encode(custom)
            )
            expectEqual(roundTrip, custom)
        } catch {
            expectTrue(false, "auto zoom settings should decode: \(error)")
        }
    }

    private static func screenRecordAutoZoomSkipsSmallSelectionsAndEmptyTelemetry() {
        expectNil(ScreenRecordAutoZoom.effectiveMaxScale(
            selectionWidth: 800,
            selectionHeight: 340,
            intensity: .strong
        ))
        // Wide, short strips still zoom a little.
        expectEqual(ScreenRecordAutoZoom.effectiveMaxScale(
            selectionWidth: 1856,
            selectionHeight: 369,
            intensity: .standard
        ), 369.0 / 240.0)
        expectEqual(ScreenRecordAutoZoom.effectiveMaxScale(
            selectionWidth: 1920,
            selectionHeight: 1080,
            intensity: .standard
        ), 1.8)
        // Short edge caps the zoom so at least 240pt stay visible.
        expectEqual(ScreenRecordAutoZoom.effectiveMaxScale(
            selectionWidth: 440,
            selectionHeight: 640,
            intensity: .strong
        ), 440.0 / 240.0)

        let empty = ScreenRecordAutoZoom.plan(
            telemetry: autoZoomTelemetry(events: []),
            intensity: .standard,
            framesPerSecond: 30
        )
        expectTrue(empty.isIdentity)
        expectTrue(empty.track.keyframes.isEmpty)
        expectEqual(empty.track.sample(at: 3), .identity(at: 3))
        expectEqual(empty.summary, "shots=0")

        let small = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(width: 400, height: 300, events: autoZoomClick(1, 0.5, 0.5)),
            intensity: .standard
        )
        expectTrue(small.isEmpty)

        let outside = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 1.3, 0.5) + autoZoomClick(2, 0.5, -0.1)),
            intensity: .standard
        )
        expectTrue(outside.isEmpty, "clicks outside the selection must not zoom")
    }

    private static func screenRecordAutoZoomSensitivityChangesShotSplitting() {
        func shotCount(_ secondClick: TimeInterval, _ sensitivity: ScreenRecordAutoZoomSensitivity) -> Int {
            ScreenRecordAutoZoom.shots(
                telemetry: autoZoomTelemetry(
                    events: autoZoomClick(1, 0.30, 0.30) + autoZoomClick(secondClick, 0.32, 0.31)
                ),
                intensity: .standard,
                tuning: sensitivity.tuning
            ).count
        }
        // A 1.5s pause keeps one shot at standard but lets a high-sensitivity camera release.
        expectEqual(shotCount(2.5, .standard), 1)
        expectEqual(shotCount(2.5, .high), 2)
        // A 2.5s pause splits at standard but a low-sensitivity camera waits through it.
        expectEqual(shotCount(3.5, .standard), 2)
        expectEqual(shotCount(3.5, .low), 1)
    }

    private static func screenRecordAutoZoomClustersClicksByTimeAndSpace() {
        // Two nearby clicks one second apart share a shot; a click 6s later gets its own.
        let timed = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(
                events: autoZoomClick(1, 0.30, 0.30) + autoZoomClick(2, 0.32, 0.31) + autoZoomClick(8, 0.7, 0.6)
            ),
            intensity: .standard
        )
        expectEqual(timed.count, 2)
        expectTrue(abs(timed[0].start - 0.3) < 1e-9)
        expectEqual(timed[0].anchorTime, 1)
        expectTrue(abs(timed[0].end - 3.2) < 1e-9)
        expectEqual(timed[0].scale, 1.8)
        expectTrue(abs(timed[0].centerX - 0.31) < 1e-9)
        expectTrue(abs(timed[1].start - 7.3) < 1e-9)
        expectTrue(abs(timed[1].end - 9.2) < 1e-9)

        // Clicks close in time but far apart split into two shots joined by a pan.
        let spatial = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.1, 0.1) + autoZoomClick(1.8, 0.9, 0.9)),
            intensity: .standard
        )
        expectEqual(spatial.count, 2)
        expectEqual(spatial[0].end, spatial[1].start, "close shots should connect into a pan")
        expectTrue(spatial[0].end >= spatial[0].anchorTime)
        expectTrue(spatial[1].start <= spatial[1].anchorTime)
        // Corner clicks are clamped so the zoomed view stays inside the frame.
        let half = 1 / (2 * spatial[0].scale)
        expectTrue(abs(spatial[0].centerX - half) < 1e-9)
        expectTrue(abs(spatial[1].centerY - (1 - half)) < 1e-9)

        // Shots separated by a short gap are joined too.
        let gap = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.4, 0.4) + autoZoomClick(3.8, 0.42, 0.4)),
            intensity: .standard
        )
        expectEqual(gap.count, 2)
        expectEqual(gap[0].end, gap[1].start)
    }

    private static func screenRecordAutoZoomHandlesDragTypingAndScroll() {
        let drag = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: [
                ScreenRecordInputEvent(time: 1, kind: .mouseDown, x: 0.2, y: 0.5, button: .left),
                ScreenRecordInputEvent(time: 1.5, kind: .mouseUp, x: 0.6, y: 0.5, button: .left)
            ]),
            intensity: .standard
        )
        expectEqual(drag.count, 1)
        expectTrue(abs(drag[0].centerX - 0.4) < 1e-9)
        // Box width 0.4 + margins → fit scale ≈ 1.79, within [1.4, 1.8].
        expectTrue(abs(drag[0].scale - 1 / 0.56) < 1e-9)
        expectTrue(abs(drag[0].end - 2.7) < 1e-9)

        let keys = stride(from: 2.0, through: 6.0, by: 0.5).map {
            ScreenRecordInputEvent(time: $0, kind: .keyDown, x: 0.5, y: 0.5)
        }
        let typing = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.5, 0.5) + keys),
            intensity: .standard
        )
        expectEqual(typing.count, 1)
        expectTrue(abs(typing[0].end - 7.2) < 1e-9, "typing after a click keeps the shot")

        let scrolls = stride(from: 1.5, through: 3.0, by: 0.1).map {
            ScreenRecordInputEvent(time: $0, kind: .scroll, x: 0.5, y: 0.5)
        }
        let scrolled = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.5, 0.5) + scrolls),
            intensity: .standard
        )
        expectEqual(scrolled.count, 1)
        expectTrue(abs(scrolled[0].end - 1.5) < 1e-9, "a long scroll ends the shot")

        // A short flick of the wheel does not.
        let flick = ScreenRecordAutoZoom.shots(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.5, 0.5) + Array(scrolls.prefix(3))),
            intensity: .standard
        )
        expectTrue(abs(flick[0].end - 2.2) < 1e-9)
    }

    private static func screenRecordAutoZoomCameraTrackStaysInBoundsWithoutOvershoot() {
        // Cursor drifts to the right edge while zoomed; the camera should follow but stay inside.
        let cursor = stride(from: 0.0, through: 10.0, by: 1.0 / 60.0).map { time in
            ScreenRecordCursorSample(time: time, x: min(0.5 + max(time - 1.5, 0) * 0.2, 0.98), y: 0.5)
        }
        let telemetry = autoZoomTelemetry(events: autoZoomClick(1, 0.5, 0.5) + autoZoomClick(2.5, 0.55, 0.5), cursor: cursor)
        let plan = ScreenRecordAutoZoom.plan(telemetry: telemetry, intensity: .standard, framesPerSecond: 30)
        expectEqual(plan.shots.count, 1)
        expectEqual(plan.track.keyframes.count, 301)
        expectEqual(plan.track.keyframes.first?.scale, 1)

        for frame in plan.track.keyframes {
            expectTrue(frame.scale >= 1 && frame.scale <= 1.8 + 1e-9, "scale out of range at \(frame.time)")
            let rect = frame.visibleRect
            expectTrue(rect.x >= -1e-9 && rect.x + rect.width <= 1 + 1e-9, "view leaves frame at \(frame.time)")
            expectTrue(rect.y >= -1e-9 && rect.y + rect.height <= 1 + 1e-9, "view leaves frame at \(frame.time)")
        }

        let atClick = plan.track.sample(at: 1.0)
        expectTrue(atClick.scale > 1.5, "camera should mostly arrive by the first click, got \(atClick.scale)")
        let following = plan.track.sample(at: 3.5)
        expectTrue(following.centerX > 0.6, "camera should follow the cursor, got \(following.centerX)")
        let after = plan.track.sample(at: 10)
        expectTrue(after.scale < 1.02, "camera should zoom back out, got \(after.scale)")

        let a = plan.track.keyframes[30]
        let b = plan.track.keyframes[31]
        let mid = plan.track.sample(at: (a.time + b.time) / 2)
        expectTrue(abs(mid.scale - (a.scale + b.scale) / 2) < 1e-9)
    }

    private static func screenRecordAutoZoomCameraEasesAndLandsOnTime() {
        expectEqual(ScreenRecordAutoZoom.cameraEase(0), 0)
        expectTrue(abs(ScreenRecordAutoZoom.cameraEase(1) - 1) < 1e-6)
        var previous = 0.0
        for step in 1...100 {
            let value = ScreenRecordAutoZoom.cameraEase(Double(step) / 100)
            expectTrue(value >= previous - 1e-9 && value <= 1 + 1e-9, "ease must be monotonic without overshoot")
            previous = value
        }
        // Soft start, quick middle, long settle.
        expectTrue(ScreenRecordAutoZoom.cameraEase(0.1) < 0.1)
        expectTrue(ScreenRecordAutoZoom.cameraEase(0.5) > 0.75)

        // Zoom-in climbs monotonically and lands exactly at the first click.
        let single = ScreenRecordAutoZoom.plan(
            telemetry: autoZoomTelemetry(events: autoZoomClick(2, 0.5, 0.5)),
            intensity: .standard,
            framesPerSecond: 30
        )
        let zoomIn = single.track.keyframes.filter { $0.time >= 1.3 && $0.time <= 2.0 }
        for (a, b) in zip(zoomIn, zoomIn.dropFirst()) {
            expectTrue(b.scale >= a.scale - 1e-9, "zoom-in must not wobble")
        }
        expectTrue(abs(single.track.sample(at: 2).scale - 1.8) < 1e-6, "camera lands on the click")

        // A long pan between connected shots pulls back mid-way, by at most half the zoom.
        let pan = ScreenRecordAutoZoom.plan(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.15, 0.15) + autoZoomClick(2.2, 0.85, 0.85)),
            intensity: .standard,
            framesPerSecond: 60
        )
        expectEqual(pan.shots.count, 2)
        let switchTime = pan.shots[1].start
        let during = pan.track.keyframes.filter { $0.time > switchTime && $0.time < switchTime + 1.0 }
        let lowest = during.map(\.scale).min() ?? 0
        expectTrue(lowest < 1.75, "long pan should pull back, got \(lowest)")
        expectTrue(lowest >= 1.8.squareRoot() - 1e-6, "pull-back limited to half the zoom, got \(lowest)")
        let landed = pan.track.sample(at: pan.shots[1].anchorTime)
        expectTrue(abs(landed.scale - 1.8) < 1e-6, "pan must land by the next click, got \(landed.scale)")
        expectTrue(abs(landed.centerX - pan.shots[1].centerX) < 1e-6)

        // A short pan stays at full zoom.
        let shortPan = ScreenRecordAutoZoom.plan(
            telemetry: autoZoomTelemetry(events: autoZoomClick(1, 0.4, 0.4) + autoZoomClick(3.6, 0.6, 0.45)),
            intensity: .standard,
            framesPerSecond: 60
        )
        expectEqual(shortPan.shots.count, 2)
        let shortDuring = shortPan.track.keyframes.filter {
            $0.time > shortPan.shots[1].start && $0.time < shortPan.shots[1].start + 0.6
        }
        expectTrue(shortDuring.allSatisfy { abs($0.scale - 1.8) < 1e-6 })
    }

    private static func screenRecordTelemetryRetimesToFirstVideoFrame() {
        let telemetry = autoZoomTelemetry(
            duration: 5,
            events: autoZoomClick(0.05, 0.5, 0.5) + autoZoomClick(2, 0.4, 0.4),
            cursor: [
                ScreenRecordCursorSample(time: 0.05, x: 0.1, y: 0.1),
                ScreenRecordCursorSample(time: 1.1, x: 0.2, y: 0.2),
                ScreenRecordCursorSample(time: 4.9, x: 0.3, y: 0.3)
            ]
        )
        let retimed = telemetry.retimed(startingAt: 0.1, duration: 4.5)
        expectEqual(retimed.duration, 4.5)
        expectEqual(retimed.cursor.count, 1, "samples before the first frame or after the end are dropped")
        expectTrue(abs(retimed.cursor[0].time - 1.0) < 1e-9)
        expectEqual(retimed.events.count, 3)
        expectEqual(retimed.events[0].kind, .mouseUp, "the mouse-down before the first frame is dropped")
        expectTrue(abs(retimed.events[0].time - 0.03) < 1e-9)
        expectTrue(abs(retimed.events[1].time - 1.9) < 1e-9)
        expectEqual(retimed.selectionWidth, telemetry.selectionWidth)
    }

    private static func screenCaptureGeometryMapsSelectionLocalAndSourceRect() {
        let selection = ScreenshotRect(x: 100, y: 200, width: 300, height: 150)
        let screen = (minX: 0.0, minY: 0.0, width: 1000.0, height: 800.0)
        let src = ScreenCaptureGeometry.sourceRect(selection: selection, screenFrame: screen)
        expectEqual(src.x, 100)
        expectEqual(src.y, 450) // 800 - 350
        expectEqual(src.width, 300)
        expectEqual(src.height, 150)

        let inside = ScreenCaptureGeometry.selectionLocalPoint(globalX: 150, globalY: 250, selection: selection)
        expectEqual(inside?.x, 50)
        expectEqual(inside?.y, 100) // maxY 350 - 250
        expectNil(ScreenCaptureGeometry.selectionLocalPoint(globalX: 10, globalY: 10, selection: selection))

        let retina = ScreenCaptureGeometry.nativePixelSize(
            pointWidth: 1470,
            pointHeight: 956,
            backingScale: 2
        )
        expectEqual(retina.width, 2940)
        expectEqual(retina.height, 1912)
        let oneX = ScreenCaptureGeometry.nativePixelSize(
            pointWidth: 1920,
            pointHeight: 1080,
            backingScale: 1
        )
        expectEqual(oneX.width, 1920)
        expectEqual(oneX.height, 1080)
        let notPointSize = ScreenCaptureGeometry.nativePixelSize(
            pointWidth: 1470,
            pointHeight: 956,
            backingScale: 2
        )
        expectTrue(notPointSize.width != 1470, "freeze width must not be SCDisplay point width")
        expectTrue(notPointSize.height != 956, "freeze height must not be SCDisplay point height")
    }

    private static func screenRecordClickPulseAndKeyHUDLogic() {
        let pulse = ScreenRecordClickPulse(x: 10, y: 20, button: .left, startedAt: 1.0)
        expectEqual(pulse.progress(at: 1.0) ?? -1, 0)
        expectTrue((pulse.progress(at: 1.11) ?? 0) > 0.4)
        expectNil(pulse.progress(at: 1.5))

        // Shift alone types capitals (passwords included): it must not reveal printable keys.
        expectFalse(ScreenRecordKeyHUDLogic.hasMeaningfulModifier(command: false, option: false, control: false))
        expectTrue(ScreenRecordKeyHUDLogic.hasMeaningfulModifier(command: true, option: false, control: false))
        expectTrue(ScreenRecordKeyHUDLogic.hasMeaningfulModifier(command: false, option: true, control: false))
        expectTrue(ScreenRecordKeyHUDLogic.hasMeaningfulModifier(command: false, option: false, control: true))
        expectFalse(ScreenRecordKeyHUDLogic.shouldDisplay(keyCode: 53, isModifierOnly: false))
        expectFalse(ScreenRecordKeyHUDLogic.shouldDisplay(keyCode: 49, isModifierOnly: false))
        expectFalse(ScreenRecordKeyHUDLogic.shouldDisplay(keyCode: 0, isModifierOnly: true))
        expectFalse(ScreenRecordKeyHUDLogic.shouldDisplay(keyCode: 0, isModifierOnly: false))
        expectTrue(ScreenRecordKeyHUDLogic.shouldDisplay(
            keyCode: 0,
            isModifierOnly: false,
            hasMeaningfulModifier: true
        ))

        var chips: [ScreenRecordKeyChip] = []
        chips = ScreenRecordKeyHUDLogic.append(chips: chips, label: "⌘C", at: 0)
        chips = ScreenRecordKeyHUDLogic.append(chips: chips, label: "A", at: 0.1)
        expectEqual(chips.count, 2)
        let visible = ScreenRecordKeyHUDLogic.visible(chips: chips, at: 0.2)
        expectEqual(visible.count, 2)
        expectEqual(ScreenRecordKeyHUDLogic.visible(chips: chips, at: 2.0).count, 0)
    }

    private static func menuBarPresentationUsesVisibleIcon() {
        expectEqual(MenuBarPresentation.default.symbolName, "doc.on.clipboard")
        expectEqual(MenuBarPresentation.default.accessibilityDescription, "PastePlus 复制历史与待办")
    }

    private static func menuBarDropdownTabsMatchUnifiedHistoryTabs() {
        expectEqual(MenuBarDropdownTab.default, .all)
        expectEqual(MenuBarDropdownTab.allCases.map(\.historyFilter), HistoryFilter.allCases)
        expectEqual(MenuBarDropdownTab.allCases.map(\.title), ["全部", "收藏", "文本", "链接", "图片", "待办", "二维码"])
        expectEqual(MenuBarDropdownTab.allCases.map(\.systemImage), HistoryFilter.allCases.map(\.systemImage))
        // 320pt panel, 8pt padding ×2, 8pt gap → two ~148pt cells fill the width.
        expectEqual(MenuBarDropdownLayout.mediaThumbLength(panelWidth: 320), 148)
    }

    private static func menuBarDropdownAnchorCentersBelowStatusItem() {
        let screen = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)
        let button = PanelScreenFrame(x: 700, y: 870, width: 28, height: 24)
        let frame = MenuBarDropdownAnchor.frame(
            buttonFrame: button,
            preferredWidth: 320,
            preferredHeight: 400,
            gapBelowStatusItem: 6,
            screenVisibleFrame: screen
        )
        expectEqual(frame.width, 320)
        expectEqual(frame.height, 400)
        expectEqual(frame.x, button.midX - 160)
        expectEqual(frame.y, button.minY - 6 - 400)
    }

    private static func menuBarDropdownAnchorClampsToScreenEdges() {
        let screen = PanelScreenFrame(x: 0, y: 0, width: 800, height: 600)
        let button = PanelScreenFrame(x: 780, y: 580, width: 28, height: 22)
        let frame = MenuBarDropdownAnchor.frame(
            buttonFrame: button,
            preferredWidth: 320,
            preferredHeight: 400,
            gapBelowStatusItem: 6,
            screenVisibleFrame: screen
        )
        expectEqual(frame.maxX, screen.maxX)
        expectTrue(frame.minY >= screen.minY)
        expectTrue(frame.maxY <= screen.maxY)
    }

    /// 跟随光标：优先右下，空间不够时分别翻到左侧或上方，始终完整留在屏幕内。
    private static func historyDeleteConfirmationDefaultsToCurrentTab() {
        var state = HistoryDeleteConfirmation(scope: .kind(.textAndLink), scopeTitle: "文本")
        expectEqual(state.focusedChoice, .cancel, "确认框默认选中取消")
        expectTrue(!state.deleteAll && !state.includeFavorites, "删除选项默认不勾选")
        expectEqual(state.deletion, HistoryDeletion(kind: .textAndLink, includingFavorites: false), "默认删除当前分类且保留收藏")
        state.moveFocus(toConfirm: true)
        expectEqual(state.focusedChoice, .confirm, "右键切到删除")
        state.moveFocus(toConfirm: false)
        expectEqual(state.focusedChoice, .cancel, "左键回到取消")
        state.toggleFocus()
        expectEqual(state.focusedChoice, .confirm, "Tab 在两个按钮间切换")

        state.setIncludeFavorites(true)
        expectEqual(state.deletion, HistoryDeletion(kind: .textAndLink, includingFavorites: true))
        state.setDeleteAll(true)
        expectEqual(state.deletion, .all(includingFavorites: true), "勾选全部后删除所有历史")
        state.setIncludeFavorites(false)
        expectEqual(state.deletion, .all(includingFavorites: false))

        state.setMatchingCount(0, for: state.deletion)
        expectTrue(!state.canConfirm, "没有可删除的记录时不能确认")
        expectEqual(state.focusedChoice, .cancel, "不可确认时焦点退回取消")
        state.moveFocus(toConfirm: true)
        expectEqual(state.focusedChoice, .cancel)
        state.setDeleteAll(false)
        expectEqual(state.matchingCount, nil, "范围变化后旧统计失效")
        expectTrue(state.canConfirm)
    }

    private static func historyDeleteConfirmationScopesFavoritesAndAll() {
        var favorites = HistoryDeleteConfirmation(scope: .favorites, scopeTitle: "收藏")
        expectEqual(favorites.deletion, HistoryDeletion(favoritesOnly: true, includingFavorites: true), "收藏分类删除全部收藏")
        expectTrue(favorites.includeFavoritesLocked)
        favorites.setDeleteAll(true)
        expectEqual(favorites.deletion, .all(includingFavorites: true), "在收藏分类删除全部时包括收藏")

        var all = HistoryDeleteConfirmation(scope: .all, scopeTitle: "全部")
        expectTrue(!all.showsDeleteAllOption, "全部分类不再显示删除全部")
        all.setDeleteAll(true)
        expectTrue(!all.deleteAll)
        expectEqual(all.deletion, .all(includingFavorites: false))

        let now = Date()
        let favoriteText = ClipboardRecord.fixture(kind: .text, preview: "a", createdAt: now, favoritedAt: now)
        let link = ClipboardRecord.fixture(kind: .link, preview: "b", createdAt: now)
        let image = ClipboardRecord.fixture(kind: .image, preview: "c", createdAt: now)
        let textOnly = HistoryDeletion(kind: .textAndLink, includingFavorites: false)
        expectEqual([favoriteText, link, image].filter(textOnly.matches).map(\.id), [link.id])
        let favoritesOnly = HistoryDeletion(favoritesOnly: true, includingFavorites: false)
        expectTrue(favoritesOnly.includingFavorites)
        expectEqual([favoriteText, link, image].filter(favoritesOnly.matches).map(\.id), [favoriteText.id])
    }

    private static func cursorPanelAnchorFlipsToFitAroundPointer() {
        let screen = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)
        let gap = CursorPanelAnchor.gap
        func frame(_ x: Double, _ y: Double, in visible: PanelScreenFrame = screen) -> PanelScreenFrame {
            CursorPanelAnchor.frame(
                cursor: PanelPoint(x: x, y: y),
                preferredWidth: 320,
                preferredHeight: 440,
                screenVisibleFrame: visible
            )
        }
        let center = frame(700, 600)
        expectEqual(center.x, 700 + gap)
        expectEqual(center.maxY, 600 - gap, "默认出现在指针右下方")

        let nearRight = frame(1400, 600)
        expectEqual(nearRight.maxX, 1400 - gap, "右侧放不下时翻到指针左侧")

        let nearBottom = frame(700, 100)
        expectEqual(nearBottom.y, 100 + gap, "下方放不下时翻到指针上方")

        let corner = frame(1435, 30)
        expectEqual(corner.maxX, 1435 - gap)
        expectEqual(corner.y, 30 + gap)

        // 上下都放不下（屏幕很矮）：贴住屏幕边缘，仍然完整可见。
        let short = PanelScreenFrame(x: 1440, y: -200, width: 800, height: 500)
        let squeezed = frame(1800, 50, in: short)
        expectTrue(squeezed.minY >= short.minY && squeezed.maxY <= short.maxY)
        expectTrue(squeezed.minX >= short.minX && squeezed.maxX <= short.maxX)
        expectEqual(squeezed.x, 1800 + gap, "副屏坐标也按指针右侧放置")

        let tiny = PanelScreenFrame(x: 0, y: 0, width: 300, height: 300)
        let clamped = frame(150, 150, in: tiny)
        expectEqual(clamped, PanelScreenFrame(x: 0, y: 0, width: 300, height: 300))
    }

    private static func menuBarDropdownTabsCycleWithTab() {
        let tabs = MenuBarDropdownTab.allCases
        expectEqual(tabs.first?.advanced(by: 1), tabs[1])
        expectEqual(tabs.last?.advanced(by: 1), tabs.first, "最后一个分类再按 Tab 回到第一个")
        expectEqual(tabs.first?.advanced(by: -1), tabs.last, "Shift+Tab 从第一个回到最后一个")
    }

    private static func panelPresentationUsesDrawersAndAutoHide() {
        expectEqual(PanelPresentation.historyDefault.edge, .bottom)
        expectEqual(PanelPresentation.todoDefault.edge, .right)
        expectTrue(AppSettings().autoHidePanels)
    }

    private static func settingsChangePolicyReportsOnlyAffectedCapabilities() {
        let base = AppSettings()
        var paused = base
        paused.isMonitoringPaused = true
        expectEqual(
            AppSettingsChange(previous: base, next: paused),
            AppSettingsChange(hotKeysChanged: false, autoHideChanged: false, themeChanged: false)
        )

        var autoHide = base
        autoHide.autoHidePanels = false
        expectEqual(
            AppSettingsChange(previous: base, next: autoHide),
            AppSettingsChange(hotKeysChanged: false, autoHideChanged: true, themeChanged: false)
        )

        var hotKey = base
        hotKey.historyHotKey = HotKey(keyCode: 8, modifierFlags: base.historyHotKey.modifierFlags)
        expectEqual(
            AppSettingsChange(previous: base, next: hotKey),
            AppSettingsChange(hotKeysChanged: true, autoHideChanged: false, themeChanged: false)
        )

        var historyItemHotKey = base
        historyItemHotKey.quickActions[0].hotKey = HotKey(keyCode: 8, modifierFlags: 0x0010_0000)
        expectEqual(
            AppSettingsChange(previous: base, next: historyItemHotKey),
            AppSettingsChange(hotKeysChanged: true, autoHideChanged: false, themeChanged: false)
        )

        var collageHotKey = base
        collageHotKey.collageHotKey = HotKey(keyCode: 8, modifierFlags: base.collageHotKey.modifierFlags)
        expectEqual(
            AppSettingsChange(previous: base, next: collageHotKey),
            AppSettingsChange(hotKeysChanged: true, autoHideChanged: false, themeChanged: false)
        )

        var screenshotHotKey = base
        screenshotHotKey.screenshotHotKey = HotKey(keyCode: 8, modifierFlags: base.screenshotHotKey.modifierFlags)
        expectEqual(
            AppSettingsChange(previous: base, next: screenshotHotKey),
            AppSettingsChange(hotKeysChanged: true, autoHideChanged: false, themeChanged: false)
        )

        var ocrScreenshotHotKey = base
        ocrScreenshotHotKey.ocrScreenshotHotKey = HotKey(
            keyCode: 8,
            modifierFlags: base.ocrScreenshotHotKey.modifierFlags
        )
        expectEqual(
            AppSettingsChange(previous: base, next: ocrScreenshotHotKey),
            AppSettingsChange(hotKeysChanged: true, autoHideChanged: false, themeChanged: false)
        )

        var paper = base
        paper.theme = .paper
        expectEqual(
            AppSettingsChange(previous: base, next: paper),
            AppSettingsChange(hotKeysChanged: false, autoHideChanged: false, themeChanged: true)
        )

        var sakura = paper
        sakura.theme = .sakura
        expectEqual(
            AppSettingsChange(previous: paper, next: sakura),
            AppSettingsChange(hotKeysChanged: false, autoHideChanged: false, themeChanged: true)
        )
    }

    private static func themeSettingDefaultsAndMigratesLegacyAppearance() {
        expectEqual(AppSettings().theme, .ink)
        expectEqual(AppSettings(appearance: .light).theme, .paper)
        var compatibilitySettings = AppSettings()
        compatibilitySettings.appearance = .light
        expectEqual(compatibilitySettings.theme, .paper)

        let json = Data(#"{"retentionDays":30}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: json)
            expectEqual(settings.theme, .ink)
            expectEqual(settings.appearance, .dark)
            expectEqual(settings.domainSettings.theme, .ink)
        } catch {
            expectTrue(false, "PersistentSettings should decode without theme fields")
        }

        let legacyJSON = Data(#"{"appearance":"light"}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: legacyJSON)
            expectEqual(settings.theme, .paper)
            expectEqual(settings.domainSettings.theme, .paper)
        } catch {
            expectTrue(false, "PersistentSettings should migrate legacy appearance")
        }

        let futureThemeJSON = Data(#"{"theme":"future-skin","appearance":"light"}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: futureThemeJSON)
            expectEqual(settings.theme, .paper)
        } catch {
            expectTrue(false, "Unknown future themes should fall back to their compatible appearance")
        }

        let paper = AppSettings(theme: .paper)
        let encoded = PersistentSettings(settings: paper)
        expectEqual(encoded.theme, .paper)
        expectEqual(encoded.appearance, .light)
        expectEqual(encoded.domainSettings.theme, .paper)

        expectEqual(AppTheme.sakura.appearance, .light)
        do {
            let data = try JSONEncoder().encode(PersistentSettings(settings: AppSettings(theme: .sakura)))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.theme, .sakura)
            expectEqual(decoded.appearance, .light)
            expectEqual(decoded.domainSettings.theme, .sakura)
        } catch {
            expectTrue(false, "Sakura theme should persist across launches")
        }

        expectEqual(AppTheme.blueprint.appearance, .dark)
        do {
            let data = try JSONEncoder().encode(PersistentSettings(settings: AppSettings(theme: .blueprint)))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.theme, .blueprint)
            expectEqual(decoded.appearance, .dark)
            expectEqual(decoded.domainSettings.theme, .blueprint)
        } catch {
            expectTrue(false, "Blueprint theme should persist across launches")
        }

        expectEqual(AppTheme.glass.appearance, .light)
        do {
            let data = try JSONEncoder().encode(PersistentSettings(settings: AppSettings(theme: .glass)))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.theme, .glass)
            expectEqual(decoded.appearance, .light)
            expectEqual(decoded.domainSettings.theme, .glass)
        } catch {
            expectTrue(false, "Glass theme should persist across launches")
        }

        expectEqual(AppTheme.pixel.appearance, .dark)
        do {
            let data = try JSONEncoder().encode(PersistentSettings(settings: AppSettings(theme: .pixel)))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.theme, .pixel)
            expectEqual(decoded.appearance, .dark)
            expectEqual(decoded.domainSettings.theme, .pixel)
        } catch {
            expectTrue(false, "Pixel theme should persist across launches")
        }

        expectEqual(AppTheme.brutalism.appearance, .dark)
        do {
            let data = try JSONEncoder().encode(PersistentSettings(settings: AppSettings(theme: .brutalism)))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.theme, .brutalism)
            expectEqual(decoded.appearance, .dark)
            expectEqual(decoded.domainSettings.theme, .brutalism)
        } catch {
            expectTrue(false, "Brutalism theme should persist across launches")
        }
    }

    private static func twoLayerThemeStyleAndPalettePersistenceAndMigration() throws {
        // 1. Style & palette catalog invariants
        for style in ThemeStyle.allCases {
            expectTrue(!style.availablePalettes.isEmpty, "every theme style must define at least one palette")
            expectTrue(style.availablePalettes.contains(style.defaultPalette), "default palette must belong to style")
            for palette in style.availablePalettes {
                expectEqual(palette.style, style)
            }
        }
        expectTrue(ThemeStyle.standard.supportsSystemAppearance)
        expectTrue(ThemeStyle.glass.supportsSystemAppearance)
        expectTrue(ThemeStyle.brutalism.supportsSystemAppearance)
        expectFalse(ThemeStyle.cyberpunk.supportsSystemAppearance)
        expectFalse(ThemeStyle.pixel.supportsSystemAppearance)
        expectTrue(ThemeStyle.allCases.allSatisfy(\.supportsTranslucency), "all 5 styles support surface opacity")

        // 2. System appearance resolution & mismatch normalization
        expectEqual(ThemeStyle.standard.resolvedPalette(for: .system, systemAppearance: .light), .paper)
        expectEqual(ThemeStyle.standard.resolvedPalette(for: .system, systemAppearance: .dark), .ink)
        expectEqual(ThemeStyle.glass.resolvedPalette(for: .system, systemAppearance: .light), .glassLight)
        expectEqual(ThemeStyle.glass.resolvedPalette(for: .system, systemAppearance: .dark), .glassDark)
        expectEqual(ThemeStyle.brutalism.resolvedPalette(for: .system, systemAppearance: .light), .brutalLight)
        expectEqual(ThemeStyle.brutalism.resolvedPalette(for: .system, systemAppearance: .dark), .brutalDark)
        expectEqual(ThemeStyle.cyberpunk.normalizedSelection(.system), .palette(.cyberNight))
        expectEqual(ThemeStyle.cyberpunk.normalizedSelection(.palette(.sakura)), .palette(.cyberNight))

        // 3. Per-style color memory & AppSettingsChange
        var settings = AppSettings()
        settings.themeStyle = .standard
        settings.themeColorSelection = .palette(.sakura)
        let sakuraStandard = settings

        settings.themeStyle = .cyberpunk
        expectEqual(settings.themeColorSelection, .palette(.cyberNight))
        expectTrue(AppSettingsChange(previous: sakuraStandard, next: settings).themeChanged)

        settings.themeStyle = .standard
        expectEqual(settings.themeColorSelection, .palette(.sakura), "switching back preserves per-style color memory")

        var systemGlass = settings
        systemGlass.themeStyle = .glass
        systemGlass.themeColorSelection = .system
        expectTrue(AppSettingsChange(previous: settings, next: systemGlass).themeChanged)

        var darkGlass = systemGlass
        darkGlass.themeColorSelection = .palette(.glassDark)
        expectTrue(AppSettingsChange(previous: systemGlass, next: darkGlass).themeChanged)

        // 4. Round-trip persistence of two-layer settings (single-string selection encoding)
        var multi = AppSettings()
        multi.themeStyle = .glass
        multi.themePalettes[.standard] = .palette(.sakura)
        multi.themePalettes[.brutalism] = .palette(.brutalLight)
        multi.themeColorSelection = .system
        multi.surfaceSolidity = 0.45

        let encodedData = try JSONEncoder().encode(PersistentSettings(settings: multi))
        let encodedJSON = String(decoding: encodedData, as: UTF8.self)
        expectTrue(encodedJSON.contains("\"system\""), "ThemeColorSelection should encode as a plain string")
        expectTrue(encodedJSON.contains("\"brutalLight\""))
        expectTrue(encodedJSON.contains("\"sakura\""))

        let decodedMulti = try JSONDecoder().decode(PersistentSettings.self, from: encodedData).domainSettings
        expectEqual(decodedMulti.themeStyle, .glass)
        expectEqual(decodedMulti.themeColorSelection, .system)
        expectEqual(decodedMulti.colorSelection(for: .standard), .palette(.sakura))
        expectEqual(decodedMulti.colorSelection(for: .brutalism), .palette(.brutalLight))
        expectEqual(decodedMulti.surfaceSolidity, 0.45)

        // 5. Legacy JSON migration & blueprint alias
        let legacySakura = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"theme":"sakura"}"#.utf8)
        ).domainSettings
        expectEqual(legacySakura.themeStyle, .standard)
        expectEqual(legacySakura.themeColorSelection, .palette(.sakura))

        let legacyBlueprint = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"theme":"blueprint"}"#.utf8)
        ).domainSettings
        expectEqual(legacyBlueprint.themeStyle, .cyberpunk)
        expectEqual(legacyBlueprint.themeColorSelection, .palette(.cyberNight))

        let legacyGlassOpacity = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"theme":"glass","themeSurfaceSolidity":{"glass":0.5}}"#.utf8)
        ).domainSettings
        expectEqual(legacyGlassOpacity.themeStyle, .glass)
        expectEqual(legacyGlassOpacity.themeColorSelection, .palette(.glassLight))
        expectEqual(legacyGlassOpacity.surfaceSolidity, 0.5)
        expectTrue(
            abs(legacyGlassOpacity.surfaceOpacity - ThemeSurfaceOpacity.opacityFromLegacySolidity(0.5, for: .glass)) < 0.001,
            "legacy glass solidity migrates to universal surfaceOpacity"
        )

        // 6. Universal per-style surface opacity (50%–100%) defaults, clamping, effectiveAlpha & persistence
        expectEqual(ThemeSurfaceOpacity.defaultOpacity(for: .glass), 0.78)
        expectEqual(ThemeSurfaceOpacity.defaultOpacity(for: .standard), 1.0)
        expectEqual(ThemeSurfaceOpacity.defaultOpacity(for: .cyberpunk), 1.0)
        expectEqual(ThemeSurfaceOpacity.clampedOpacity(0.1), ThemeSurfaceOpacity.minimumOpacity)
        expectEqual(ThemeSurfaceOpacity.clampedOpacity(2.0), ThemeSurfaceOpacity.maximumOpacity)
        expectEqual(
            ThemeSurfaceOpacity.effectiveAlpha(baseAlpha: 1.0, surfaceOpacity: 0.70, style: .cyberpunk),
            0.70
        )
        expectTrue(
            ThemeSurfaceOpacity.effectiveAlpha(baseAlpha: 1.0, surfaceOpacity: 0.70, style: .cyberpunk, isElevatedSurface: true) > 0.70
        )
        expectEqual(
            ThemeSurfaceOpacity.effectiveAlpha(baseAlpha: 0.58, surfaceOpacity: 0.78, style: .glass),
            0.58
        )
        expectEqual(
            ThemeSurfaceOpacity.effectiveAlpha(baseAlpha: 0.58, surfaceOpacity: 1.0, style: .glass),
            1.0
        )

        var opacitySettings = AppSettings()
        opacitySettings.themeStyle = .cyberpunk
        expectEqual(opacitySettings.surfaceOpacity, 1.0)
        expectFalse(opacitySettings.isCustomSurfaceOpacity)
        opacitySettings.surfaceOpacity = 0.68
        expectTrue(opacitySettings.isCustomSurfaceOpacity)
        opacitySettings.themeStyle = .standard
        expectEqual(opacitySettings.surfaceOpacity, 1.0, "opacity is stored per theme style")
        opacitySettings.surfaceOpacity = 0.75
        let encodedOpacity = try JSONEncoder().encode(PersistentSettings(settings: opacitySettings))
        let decodedOpacity = try JSONDecoder().decode(PersistentSettings.self, from: encodedOpacity).domainSettings
        expectEqual(decodedOpacity.themeStyleSurfaceOpacity[.cyberpunk], 0.68)
        expectEqual(decodedOpacity.themeStyleSurfaceOpacity[.standard], 0.75)

        let blueprintStyleAlias = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"themeStyle":"blueprint"}"#.utf8)
        ).domainSettings
        expectEqual(blueprintStyleAlias.themeStyle, .cyberpunk)
        expectEqual(blueprintStyleAlias.themeColorSelection, .palette(.cyberNight))
    }

    private static func clotheslineRailSoftnessDefaultsAndPersistence() throws {
        expectEqual(ClotheslineRailSoftness.clamped(.nan), 0)
        expectEqual(ClotheslineRailSoftness.clamped(-0.5), 0)
        expectEqual(ClotheslineRailSoftness.clamped(2.0), 1)
        expectEqual(ClotheslineRailSoftness.sagOffset(softness: 0), 0)
        expectTrue(ClotheslineRailSoftness.sagOffset(softness: 1.0, weight: 1.0) == ClotheslineRailSoftness.maxSag)
        expectTrue(
            ClotheslineRailSoftness.sagOffset(softness: 0.8, weight: 1.15)
                > ClotheslineRailSoftness.sagOffset(softness: 0.8, weight: 0.95)
        )

        let fullSag = ClotheslineRailSoftness.viewportSag(softness: 1.0, isAnyCardLifted: false)
        let liftedSag = ClotheslineRailSoftness.viewportSag(softness: 1.0, isAnyCardLifted: true)
        expectEqual(fullSag, ClotheslineRailSoftness.maxSag)
        expectTrue(liftedSag > 0 && liftedSag < fullSag)

        let anchor = ClotheslineRailSoftness.anchorInset
        let vpWidth: Double = 1200
        expectEqual(ClotheslineRailSoftness.catenaryOffsetY(x: anchor, viewportWidth: vpWidth, sag: 20), 0)
        expectEqual(ClotheslineRailSoftness.catenaryOffsetY(x: vpWidth - anchor, viewportWidth: vpWidth, sag: 20), 0)
        expectTrue(abs(ClotheslineRailSoftness.catenaryOffsetY(x: vpWidth / 2, viewportWidth: vpWidth, sag: 20) - 20) < 0.001)
        expectTrue(
            abs(
                ClotheslineRailSoftness.catenaryOffsetY(x: 300, viewportWidth: vpWidth, sag: 20)
                    - ClotheslineRailSoftness.catenaryOffsetY(x: vpWidth - 300, viewportWidth: vpWidth, sag: 20)
            ) < 1e-9
        )
        expectTrue(ClotheslineRailSoftness.catenarySlopeDegrees(x: 200, viewportWidth: vpWidth, sag: 20) > 0)
        expectTrue(abs(ClotheslineRailSoftness.catenarySlopeDegrees(x: vpWidth / 2, viewportWidth: vpWidth, sag: 20)) < 0.001)
        expectTrue(ClotheslineRailSoftness.catenarySlopeDegrees(x: vpWidth - 200, viewportWidth: vpWidth, sag: 20) < 0)

        expectEqual(
            ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 40, totalTravel: 50, softness: 0.5),
            0,
            "micro velocity should not trigger scroll-stop swing"
        )
        expectEqual(
            ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 500, totalTravel: 4, softness: 0.5),
            0,
            "micro travel should not trigger scroll-stop swing"
        )
        let slowRight = ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 300, totalTravel: 120, softness: 0.5)
        let fastRight = ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 2000, totalTravel: 400, softness: 0.5)
        let fastLeft = ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: -2000, totalTravel: -400, softness: 0.5)
        let fastSoft = ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 2400, totalTravel: 500, softness: 1.0)
        let fastFirm = ClotheslineRailSoftness.scrollStopKickDegrees(peakVelocity: 2400, totalTravel: 500, softness: 0.0)
        expectTrue(slowRight > 0 && slowRight <= 1.5, "slow scroll should produce a gentle, restrained swing")
        expectTrue(fastRight > slowRight && fastSoft <= 6.5, "faster scroll should produce larger but restrained swing kick")
        expectTrue(abs(fastRight + fastLeft) < 1e-9, "opposite scroll directions should produce symmetric opposite kicks")
        expectTrue(fastSoft > fastFirm, "softer rail should allow larger max pendulum amplitude")

        expectEqual(
            ClotheslineRailSoftness.scrollTiltDegrees(velocity: 40, softness: 0.5),
            0,
            "micro velocity should not tilt cards"
        )
        let tiltSlowRight = ClotheslineRailSoftness.scrollTiltDegrees(velocity: 400, softness: 0.5)
        let tiltFastRight = ClotheslineRailSoftness.scrollTiltDegrees(velocity: 1800, softness: 0.5)
        let tiltFastLeft = ClotheslineRailSoftness.scrollTiltDegrees(velocity: -1800, softness: 0.5)
        let tiltFastSoft = ClotheslineRailSoftness.scrollTiltDegrees(velocity: 2400, softness: 1.0)
        let tiltFastFirm = ClotheslineRailSoftness.scrollTiltDegrees(velocity: 2400, softness: 0.0)
        expectTrue(tiltSlowRight < 0, "scrolling right should lean cards left (negative degrees)")
        expectTrue(abs(tiltFastRight) > abs(tiltSlowRight), "faster scroll should tilt more than slower scroll")
        expectTrue(abs(tiltFastRight + tiltFastLeft) < 1e-9, "opposite scroll directions should tilt symmetrically")
        expectTrue(abs(tiltFastSoft) > abs(tiltFastFirm) && abs(tiltFastSoft) <= 5.0, "softer rail allows larger bounded tilt")
        expectTrue(tiltFastRight < 0 && fastRight > 0, "active tilt leans left while stop inertia overshoots opposite")

        var settings = AppSettings()
        settings.themeStyle = .cyberpunk
        expectEqual(settings.effectiveClotheslineRailSoftness, 0.0)
        settings.themeStyle = .pixel
        expectEqual(settings.effectiveClotheslineRailSoftness, 0.35)

        var overridden = settings
        overridden.clotheslineRailSoftness = 0.85
        expectEqual(overridden.effectiveClotheslineRailSoftness, 0.85)
        expectTrue(AppSettingsChange(previous: settings, next: overridden).themeChanged)

        let data = try JSONEncoder().encode(PersistentSettings(settings: overridden))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data).domainSettings
        expectEqual(decoded.clotheslineRailSoftness, 0.85)
        expectEqual(decoded.effectiveClotheslineRailSoftness, 0.85)

        let clampedJSON = try JSONDecoder().decode(
            PersistentSettings.self,
            from: Data(#"{"clotheslineRailSoftness":5.0}"#.utf8)
        ).domainSettings
        expectEqual(clampedJSON.clotheslineRailSoftness, 1.0)
    }

    private static func launchAtLoginStatusProvidesSwitchSemantics() {
        expectTrue(LaunchAtLoginStatus.enabled.isSwitchOn)
        expectTrue(LaunchAtLoginStatus.enabled.canToggle)
        expectFalse(LaunchAtLoginStatus.notRegistered.isSwitchOn)
        expectTrue(LaunchAtLoginStatus.notRegistered.canToggle)
        expectTrue(LaunchAtLoginStatus.requiresApproval.isSwitchOn)
        expectTrue(LaunchAtLoginStatus.requiresApproval.canToggle)
        expectFalse(LaunchAtLoginStatus.notFound.isSwitchOn)
        expectTrue(LaunchAtLoginStatus.notFound.canToggle)
    }

    private static func pinnedPanelDisablesAutoHide() {
        expectFalse(PanelPinPolicy.effectiveAutoHide(requestedAutoHide: true, isPinned: true))
        expectTrue(PanelPinPolicy.effectiveAutoHide(requestedAutoHide: true, isPinned: false))
        expectFalse(PanelPinPolicy.effectiveAutoHide(requestedAutoHide: false, isPinned: true))
    }

    private static func childInteractionsSuspendAutoHide() {
        expectFalse(PanelPinPolicy.allowsAutomaticHide(
            autoHideEnabled: true,
            isPinned: false,
            isAnimatingHide: false,
            isSuspended: true
        ))
        expectTrue(PanelPinPolicy.allowsAutomaticHide(
            autoHideEnabled: true,
            isPinned: false,
            isAnimatingHide: false,
            isSuspended: false
        ))
    }

    private static func resignKeyInsidePanelDoesNotAutoHide() {
        let frame = PanelScreenFrame(x: 100, y: 80, width: 400, height: 600)
        expectFalse(PanelPinPolicy.shouldHideOnResignKey(
            autoHideEnabled: true,
            isPinned: false,
            isAnimatingHide: false,
            isSuspended: false,
            mouseLocation: PanelPoint(x: 120, y: 400),
            panelFrame: frame
        ))
        expectTrue(PanelPinPolicy.shouldHideOnResignKey(
            autoHideEnabled: true,
            isPinned: false,
            isAnimatingHide: false,
            isSuspended: false,
            mouseLocation: PanelPoint(x: 20, y: 400),
            panelFrame: frame
        ))
        expectFalse(PanelPinPolicy.shouldHideOnResignKey(
            autoHideEnabled: true,
            isPinned: false,
            isAnimatingHide: false,
            isSuspended: true,
            mouseLocation: PanelPoint(x: 20, y: 400),
            panelFrame: frame
        ))
    }

    private static func fuzzySearchMatchesSubsequence() {
        let records = [
            ClipboardRecord.fixture(kind: .text, preview: "Fix parser state bug", text: "Fix parser state bug", createdAt: .constant),
            ClipboardRecord.fixture(kind: .text, preview: "Write release notes", text: "Write release notes", createdAt: .constant)
        ]

        let result = FuzzySearch.filter(records, query: "fps")

        expectEqual(result.map(\.preview), ["Fix parser state bug"])
    }

    private static func panelPresentationIsCompact() {
        // 标准卡片与晾衣架卡片同尺寸，抽屉高度固定为顶栏 + 一行卡片。
        expectEqual(HistoryPanelLayout.cardWidth, ClotheslineLayout.cardWidth)
        expectEqual(HistoryPanelLayout.cardHeight, ClotheslineLayout.cardHeight)
        expectEqual(HistoryPanelLayout.requiredHeight, 245)
        expectEqual(PanelPresentation.historyDefault.minimumLength, HistoryPanelLayout.requiredHeight)
        expectEqual(PanelPresentation.historyDefault.maximumLength, HistoryPanelLayout.requiredHeight)
    }

    private static func clotheslinePresentationFitsHangingCards() {
        expectEqual(PanelPresentation.historyClothesline.edge, .bottom)
        expectTrue(PanelPresentation.historyClothesline.maximumLength >= ClotheslineLayout.cardHeight)

        // 工具条预算 + 横杆 + 挂点 + 卡片 + 阴影余量，整条竖直链路必须放得进抽屉。
        let required = ClotheslineLayout.requiredHeight
        expectTrue(
            required <= PanelPresentation.historyClothesline.minimumLength,
            "晾衣架所需高度 \(required) 应不超过最小抽屉高度"
        )
        expectTrue(
            PanelPresentation.historyClothesline.minimumLength
                <= PanelPresentation.historyClothesline.maximumLength
        )
    }

    private static func historyPanelStyleDefaultsToCardsAndSurvivesLegacyPayload() throws {
        expectEqual(AppSettings().historyPanelStyle, .cards)
        expectEqual(PersistentSettings().historyPanelStyle, .cards)

        let legacy = Data(#"{"schemaVersion":1,"retentionDays":30}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: legacy)
        expectEqual(decoded.historyPanelStyle, .cards, "旧配置缺少字段时回落到标准卡片栏")

        var settings = AppSettings()
        settings.historyPanelStyle = .clothesline
        let persistent = PersistentSettings(settings: settings)
        expectEqual(persistent.historyPanelStyle, .clothesline)
        expectEqual(persistent.domainSettings.historyPanelStyle, .clothesline)

        let roundTrip = try JSONDecoder().decode(
            PersistentSettings.self,
            from: JSONEncoder().encode(persistent)
        )
        expectEqual(roundTrip.historyPanelStyle, .clothesline)

        settings.historyPanelStyle = .cursor
        let cursorRoundTrip = try JSONDecoder().decode(
            PersistentSettings.self,
            from: JSONEncoder().encode(PersistentSettings(settings: settings))
        )
        expectEqual(cursorRoundTrip.domainSettings.historyPanelStyle, .cursor)
        let unknown = Data(#"{"schemaVersion":1,"historyPanelStyle":"future"}"#.utf8)
        expectEqual(try JSONDecoder().decode(PersistentSettings.self, from: unknown).historyPanelStyle, .cards, "未知形态回落到标准卡片栏")
    }

    private static func panelPlacementDefaultsAndSurvivesLegacyPayload() throws {
        expectEqual(AppSettings().historyPanelPlacement, .bottom)
        expectEqual(AppSettings().todoPanelPlacement, .right)

        let legacy = Data(#"{"schemaVersion":1,"retentionDays":30}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: legacy)
        expectEqual(decoded.historyPanelPlacement, .bottom, "旧配置缺少字段时历史面板仍在底部")
        expectEqual(decoded.todoPanelPlacement, .right, "旧配置缺少字段时待办面板仍在右侧")

        var settings = AppSettings()
        settings.historyPanelPlacement = .top
        settings.todoPanelPlacement = .left
        let roundTrip = try JSONDecoder().decode(
            PersistentSettings.self,
            from: JSONEncoder().encode(PersistentSettings(settings: settings))
        ).domainSettings
        expectEqual(roundTrip.historyPanelPlacement, .top)
        expectEqual(roundTrip.todoPanelPlacement, .left)

        let change = AppSettingsChange(previous: AppSettings(), next: settings)
        expectTrue(change.panelPlacementChanged)
        expectFalse(change.historyPanelStyleChanged)
        expectFalse(AppSettingsChange(previous: settings, next: settings).panelPlacementChanged)
    }

    private static func panelPresentationFramesFollowConfiguredEdge() {
        let screen = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 875)

        let bottom = PanelPresentation.historyDefault.frame(in: screen)
        let top = PanelPresentation.historyDefault.placed(at: .top).frame(in: screen)
        expectEqual(bottom.y, 0)
        expectEqual(top.maxY, screen.maxY, "顶部历史面板贴住可见区域上沿")
        expectEqual(top.width, screen.width)
        expectEqual(top.height, bottom.height, "换边不改变面板高度")

        let right = PanelPresentation.todoDefault.frame(in: screen)
        let left = PanelPresentation.todoDefault.placed(at: .left).frame(in: screen)
        expectEqual(right.maxX, screen.maxX)
        expectEqual(left.x, screen.x, "左侧待办面板贴住可见区域左沿")
        expectEqual(left.height, screen.height)
        expectEqual(left.width, right.width, "换边不改变面板宽度")

        expectEqual(DrawerAnimationPolicy.hiddenFrame(edge: .top, targetFrame: top).y, screen.maxY)
        expectEqual(DrawerAnimationPolicy.hiddenFrame(edge: .left, targetFrame: left).maxX, screen.x)
        expectEqual(HistoryPanelPlacement.top.edge, .top)
        expectEqual(TodoPanelPlacement.left.edge, .left)
    }

    private static func historyFilterMapsToQueryRules() {
        expectEqual(HistoryFilter.all.queryKind, .all)
        expectEqual(HistoryFilter.favorites.queryKind, .all)
        expectEqual(HistoryFilter.text.queryKind, .text)
        expectEqual(HistoryFilter.link.queryKind, .link)
        expectEqual(HistoryFilter.image.queryKind, .image)
        expectTrue(HistoryFilter.favorites.favoritesOnly)
        expectFalse(HistoryFilter.all.favoritesOnly)
        expectEqual(HistoryFilter.allCases.count, 7)
    }

    private static func clotheslineDoubleClickIgnoresMissingClickCount() {
        let card = UUID()
        let first = ClotheslineClickPolicy.Press(time: 10, x: 100, y: 100, recordID: card)
        func press(time: Double, x: Double = 100, y: Double = 100, record: UUID = card) -> ClotheslineClickPolicy.Press {
            ClotheslineClickPolicy.Press(time: time, x: x, y: y, recordID: record)
        }
        // macOS 27.3 beta 上第二下的 clickCount 仍是 1，也要认成双击。
        expectTrue(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 10.25, x: 102, y: 99), systemClickCount: 1, interval: 0.5
        ))
        expectTrue(ClotheslineClickPolicy.isDoubleClick(
            previous: nil, current: press(time: 10.25), systemClickCount: 2, interval: 0.5
        ), "系统报 2 时直接成立")
        expectFalse(ClotheslineClickPolicy.isDoubleClick(
            previous: nil, current: press(time: 10.25), systemClickCount: 1, interval: 0.5
        ), "第一下不是双击")
        expectFalse(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 10.6), systemClickCount: 1, interval: 0.5
        ), "超过双击间隔")
        // 系统双击速度调到最快（间隔很短）时，仍按默认 0.5 秒判定。
        expectTrue(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 10.4), systemClickCount: 1, interval: 0.15
        ), "双击速度调快的用户也能双击")
        // 系统设得更慢时按系统设置。
        expectTrue(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 11.2), systemClickCount: 1, interval: 1.5
        ), "双击速度调慢时沿用系统间隔")
        expectFalse(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 10.2, x: 120), systemClickCount: 1, interval: 0.5
        ), "两下位置差太远")
        expectFalse(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 10.2, record: UUID()), systemClickCount: 1, interval: 0.5
        ), "两下落在不同卡片")
        expectFalse(ClotheslineClickPolicy.isDoubleClick(
            previous: first, current: press(time: 9.9), systemClickCount: 1, interval: 0.5
        ), "时间倒退不算")
    }

    private static func clotheslineDropPolicyDecidesOutcome() {
        // 目标已原生接收：不再重复粘贴。
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: true, dropDistance: 0),
            .acceptedNatively,
            "原生接收后不应再合成粘贴"
        )
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: true, dropDistance: 400),
            .acceptedNatively
        )

        // 目标没接收，但落点几乎没动：属于原地松手，取消。
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: false, dropDistance: 0),
            .cancelled,
            "原地松手应判定为取消"
        )
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: false, dropDistance: ClotheslineDropPolicy.cancelDistance - 0.1),
            .cancelled
        )

        // 目标没接收且确实拖到了别处：走合成 ⌘V 降级。
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: false, dropDistance: ClotheslineDropPolicy.cancelDistance + 0.1),
            .needsSynthesizedPaste,
            "拖到目标 App 后应降级为合成粘贴"
        )
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: false, dropDistance: 500),
            .needsSynthesizedPaste
        )

        // 用户按 Esc 取消：即使光标已经离开起点，也必须判定为取消，
        // 不能把内容塞进别的应用。
        expectEqual(
            ClotheslineDropPolicy.outcome(
                operationAccepted: false,
                dropDistance: 500,
                reason: .cancelledByUser
            ),
            .cancelled,
            "用户按 Esc 取消后不应粘贴"
        )
        expectEqual(
            ClotheslineDropPolicy.outcome(
                operationAccepted: false,
                dropDistance: 0,
                reason: .cancelledByUser
            ),
            .cancelled
        )

        // 标准面板不透明：在面板里松手是放弃，不能粘贴到被它盖住的应用里。
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: false, dropDistance: 500, isInsidePanel: true),
            .cancelled,
            "在面板里松手不应粘贴到下面的应用"
        )

        // 拖放期间收不到 Esc，靠鼠标键还按着认出来。
        expectEqual(ClotheslineDropPolicy.endReason(sawEscape: false, isButtonDown: true), .cancelledByUser, "没松手就结束了，只能是按了 Esc")
        expectEqual(ClotheslineDropPolicy.endReason(sawEscape: true, isButtonDown: false), .cancelledByUser)
        expectEqual(ClotheslineDropPolicy.endReason(sawEscape: false, isButtonDown: false), .rejectedByTarget)

        // 桌面和程序坞粘贴不了内容。
        expectFalse(ClotheslineDropPolicy.takesPaste(bundleIdentifier: "com.apple.finder"), "松在桌面上等于放弃")
        expectFalse(ClotheslineDropPolicy.takesPaste(bundleIdentifier: "com.apple.dock"))
        expectTrue(ClotheslineDropPolicy.takesPaste(bundleIdentifier: "com.apple.TextEdit"))
        expectTrue(ClotheslineDropPolicy.takesPaste(bundleIdentifier: nil))
        expectEqual(
            ClotheslineDropPolicy.outcome(operationAccepted: true, dropDistance: 500, isInsidePanel: true),
            .acceptedNatively
        )
    }

    private static func deviceBarFitsItsPanel() {
        let two = DeviceBarLayout.strip(ideals: [90, 160], available: 1200, chipHeight: 36)
        expectEqual(two.chips.map(\.width), [DeviceBarLayout.minimumChipWidth, 160], "名字短的不小于最小宽度")
        expectEqual(two.chips[1].x, two.chips[0].maxX + DeviceBarLayout.spacing)
        expectEqual(two.width, two.chips[1].maxX + DeviceBarLayout.bleed)
        expectEqual(two.height, 36 + 2 * DeviceBarLayout.bleed)

        // 放不下时先收窄长名字，再省去排在后面的设备，不会伸到面板外面。
        let narrow = DeviceBarLayout.strip(ideals: [120, 210, 210], available: 460, chipHeight: 36)
        expectEqual(narrow.chips.count, 3)
        expectEqual(narrow.chips[0].width, 120, "短名字不受影响")
        expectTrue(narrow.width - 2 * DeviceBarLayout.bleed <= 460)
        let crowded = DeviceBarLayout.strip(ideals: Array(repeating: 200, count: 12), available: 700, chipHeight: 36)
        expectEqual(crowded.chips.count, 5)
        expectTrue(crowded.width - 2 * DeviceBarLayout.bleed <= 700)

        for count in 1...6 {
            let small = DeviceBarLayout.shared(count: count, width: 320, height: 74)
            expectEqual(small.chips.count, min(count, DeviceBarLayout.maximumSharedChips))
            expectEqual(small.style, count > 2 ? .tiles : .shared)
            expectTrue(abs((small.chips.last?.maxX ?? 0) - (DeviceBarLayout.bleed + 320 - DeviceBarLayout.spacing)) < 0.01, "平分整个宽度")
            expectTrue(small.chips.allSatisfy { $0.y >= DeviceBarLayout.bleed && $0.maxY <= DeviceBarLayout.bleed + 74 })
        }
    }

    private static func deviceBarFindsTheDeviceUnderThePointer() {
        let layout = DeviceBarLayout.strip(ideals: [120, 120], available: 1200, chipHeight: 36)
        let (first, second) = (layout.chips[0], layout.chips[1])
        let middle = first.y + first.height / 2
        expectEqual(layout.chip(at: PanelPoint(x: first.x + 4, y: middle)), 0)
        expectEqual(layout.chip(at: PanelPoint(x: first.maxX + 1, y: middle)), 0, "两台设备之间归更近的一台")
        expectEqual(layout.chip(at: PanelPoint(x: second.x - 1, y: middle)), 1)
        expectEqual(layout.chip(at: PanelPoint(x: first.x + 4, y: first.maxY + DeviceBarLayout.reach - 1)), 0, "稍微偏出一点也算")
        expectEqual(layout.chip(at: PanelPoint(x: first.x + 4, y: first.maxY + DeviceBarLayout.reach + 1)), nil)
        expectEqual(DeviceBarLayout.shared(count: 0, width: 320, height: 74).chip(at: PanelPoint(x: 0, y: 0)), nil)
    }

    private static func clotheslineDragSessionTrackerValidatesActiveSession() {
        var tracker = ClotheslineDropPolicy.SessionTracker()
        let first = UUID()
        let second = UUID()

        expectFalse(tracker.isActive, "初始不应有活跃拖放会话")
        expectFalse(tracker.matches(first))

        // 发起拖拽后，即使源视图（如收藏夹气泡）已离窗，只要未 reset，原会话仍有效。
        tracker.begin(first)
        expectTrue(tracker.isActive)
        expectTrue(tracker.matches(first))
        expectFalse(tracker.matches(second))

        // 新拖拽会取代旧会话，旧会话迟到的结束回调必须被忽略。
        tracker.begin(second)
        expectFalse(tracker.matches(first), "旧会话不应命中已被新会话取代的状态")
        expectTrue(tracker.matches(second))

        // 面板隐藏或形态切换调用 reset 后，当前会话失效。
        tracker.reset()
        expectFalse(tracker.isActive)
        expectFalse(tracker.matches(second), "复位后迟到的结束回调必须被忽略")
    }

    private static func clotheslineRodAnchorsAlignWithCells() {
        let cardCount = 6
        let contentWidth = ClotheslineLayout.contentWidth(cardCount: cardCount)

        // 卡片之间不重叠：相邻挂点间距不小于卡片宽度。
        let firstX = ClotheslineLayout.clipX(index: 0)
        let secondX = ClotheslineLayout.clipX(index: 1)
        expectTrue(secondX - firstX >= ClotheslineLayout.cardWidth, "相邻挂点间距应不小于卡片宽度")
        expectTrue(
            abs((secondX - firstX) - ClotheslineLayout.cardPitch) < 0.001,
            "相邻挂点间距必须等于一格宽度"
        )

        // 内容总宽 = 起点留白 + 每格宽度 × 张数 + 终点留白。
        let expectedWidth = ClotheslineLayout.leadingPadding
            + Double(cardCount) * ClotheslineLayout.cardPitch
            + ClotheslineLayout.trailingPadding
        expectTrue(
            abs(contentWidth - expectedWidth) < 0.001,
            "内容宽度必须等于留白 + 逐格宽度"
        )

        // 首张卡片的左缘落在起点留白之后，末张卡片的右缘与内容末端之间留有终点留白，
        // 横杆端帽才有位置。
        expectTrue(
            ClotheslineLayout.clipX(index: 0) - ClotheslineLayout.cardWidth / 2
                >= ClotheslineLayout.leadingPadding,
            "首张卡片必须让开横杆起端"
        )
        let lastCardRight = ClotheslineLayout.clipX(index: cardCount - 1)
            + ClotheslineLayout.cardWidth / 2
        expectTrue(
            contentWidth - lastCardRight >= ClotheslineLayout.trailingPadding - 0.001,
            "末张卡片之后必须留出横杆终端"
        )

        // 空列表只剩两端留白；负数张数不能产生负宽度。
        expectTrue(
            abs(ClotheslineLayout.contentWidth(cardCount: 0)
                - (ClotheslineLayout.leadingPadding + ClotheslineLayout.trailingPadding)) < 0.001
        )
        expectTrue(ClotheslineLayout.contentWidth(cardCount: -3) >= 0)

        // 卡片挂在横杆下方，不与横杆重叠；滚动区高度容得下卡片与阴影。
        expectTrue(
            ClotheslineLayout.cardTop >= ClotheslineLayout.rodInset + ClotheslineLayout.rodThickness,
            "卡片顶部必须在横杆下沿之下"
        )
        expectTrue(
            ClotheslineLayout.railHeight
                >= ClotheslineLayout.cardTop + ClotheslineLayout.cardHeight,
            "滚动区必须容得下整张卡片"
        )
        expectTrue(
            abs(ClotheslineLayout.requiredHeight
                - (ClotheslineLayout.toolbarZoneHeight + ClotheslineLayout.railHeight)) < 0.001
        )

        // 静止偏转角：落在允许范围内，同一个种子永远得到同一个角度。
        for seed: UInt32 in [0, 1, 7, 499, 500, 998, 999, 1_000, 123_456, UInt32.max] {
            let angle = ClotheslineLayout.restingAngle(seed: seed)
            expectTrue(
                abs(angle) <= ClotheslineLayout.maxRestingAngle + 0.001,
                "种子 \(seed) 的偏转角 \(angle) 超出范围"
            )
            expectEqual(angle, ClotheslineLayout.restingAngle(seed: seed), "同一种子必须得到同一角度")
        }
        expectTrue(
            ClotheslineLayout.restingAngle(seed: 1) != ClotheslineLayout.restingAngle(seed: 700),
            "不同种子应得到不同角度"
        )
    }

    private static func historyPanelBodyHeightStaysWithinDrawer() {
        let bodyHeight = HistoryPanelLayout.bodyHeight(totalHeight: PanelPresentation.historyDefault.maximumLength)

        expectEqual(bodyHeight, HistoryPanelLayout.cardHeight + HistoryPanelLayout.railVerticalPadding * 2)
        expectTrue(bodyHeight < PanelPresentation.historyDefault.maximumLength)
    }

    private static func historyEmptyCardFitsWithinRailWithBorderClearance() {
        let bodyHeight = HistoryPanelLayout.bodyHeight(totalHeight: PanelPresentation.historyDefault.maximumLength)
        let emptyHeight = HistoryPanelLayout.emptyCardHeight(bodyHeight: bodyHeight)

        // 空状态卡片高度与标准历史卡片一致，加上下留白恰好填满内容区，不会把底边框推出裁剪边界。
        expectEqual(emptyHeight, HistoryPanelLayout.cardHeight)
        expectEqual(emptyHeight + HistoryPanelLayout.railVerticalPadding * 2, bodyHeight)

        // 下留白须大于 `pasteCardSurface()` 的描边外溢 (0.5pt) 与阴影纵向范围 (y=3 + radius=5 = 8pt)。
        let borderAndShadowDownwardExtent = 0.5 + 8.0
        expectTrue(
            HistoryPanelLayout.railVerticalPadding >= borderAndShadowDownwardExtent,
            "空卡片底部留白 \(HistoryPanelLayout.railVerticalPadding) 应容纳边框与阴影 (\(borderAndShadowDownwardExtent))"
        )

        // 极端矮容器下也不会得出负高度，且总高度不超出容器。
        expectEqual(HistoryPanelLayout.emptyCardHeight(bodyHeight: 16), 0)
    }

    private static func clotheslineEmptyCardFitsWithinRailAtMaxSoftness() {
        let maxHangDropOffset = 9.0 // ThemeClotheslineFastenerStyle.dualCables (glass)
        let maxSag = ClotheslineRailSoftness.viewportSag(softness: 1.0, isAnyCardLifted: false)
        let emptyCardAngle = -1.2
        let bottomY = ClotheslineLayout.maxCardBottomY(
            hangDropOffset: maxHangDropOffset,
            sag: maxSag,
            angleDegrees: emptyCardAngle
        )

        // 0.5pt 底边框描边外溢 + 常规卡片阴影 (offset.height=5 + radius=8 = 13pt) 须全部留在 railHeight 内。
        expectTrue(bottomY + 0.5 <= ClotheslineLayout.railHeight, "晾衣架空卡片底边框不应超出 railHeight")
        expectTrue(bottomY + 13.0 <= ClotheslineLayout.railHeight, "晾衣架空卡片底部阴影不应超出 railHeight")
    }

    private static func historyQRCodeComposerIsSingleLineAndPreviewless() {
        expectEqual(HistoryPanelLayout.qrInputHeight, 30)
        expectFalse(HistoryPanelLayout.qrComposerShowsPreview)
    }

    private static func qrCodeGridUsesCompactScannableCards() {
        expectEqual(QRCodeGridPresentation.cardMinimumWidth, 238)
        expectEqual(QRCodeGridPresentation.cardMaximumWidth, 260)
        expectEqual(QRCodeGridPresentation.imageLength, 188)
        expectTrue(QRCodeGridPresentation.twoColumnsFit(in: PanelPresentation.todoDefault.maximumLength))
        expectFalse(QRCodeGridPresentation.twoColumnsFit(in: PanelPresentation.todoDefault.minimumLength))
    }

    private static func drawerScreenSelectionPrefersWorkingWindowScreen() {
        let builtIn = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)
        let external = PanelScreenFrame(x: 1440, y: 0, width: 2560, height: 1440)

        let selected = DrawerScreenSelection.visibleFrame(
            preferredWindowFrame: PanelScreenFrame(x: 1600, y: 200, width: 1200, height: 800),
            mouseLocation: PanelPoint(x: 600, y: 400),
            screenFrames: [builtIn, external],
            currentPanelFrame: nil,
            fallbackFrame: builtIn
        )

        expectEqual(selected, external)
    }

    private static func drawerScreenSelectionFallsBackToMouseScreen() {
        let builtIn = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)
        let external = PanelScreenFrame(x: 1440, y: 0, width: 2560, height: 1440)

        let selected = DrawerScreenSelection.visibleFrame(
            mouseLocation: PanelPoint(x: 1800, y: 600),
            screenFrames: [builtIn, external],
            currentPanelFrame: nil,
            fallbackFrame: builtIn
        )

        expectEqual(selected, external)
    }

    private static func drawerScreenSelectionUsesLargestWindowIntersection() {
        let left = PanelScreenFrame(x: -1920, y: 0, width: 1920, height: 1080)
        let main = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)

        let selected = DrawerScreenSelection.visibleFrame(
            preferredWindowFrame: PanelScreenFrame(x: -400, y: 100, width: 1000, height: 700),
            mouseLocation: PanelPoint(x: -1200, y: 400),
            screenFrames: [left, main],
            currentPanelFrame: nil,
            fallbackFrame: main
        )

        expectEqual(selected, main)
    }

    private static func drawerSlideFallsBackToFadeWhenHiddenFrameCrossesAnotherScreen() {
        let builtIn = PanelScreenFrame(x: 0, y: 0, width: 1470, height: 923)
        let externalAbove = PanelScreenFrame(x: -208, y: 956, width: 1920, height: 1080)
        let historyTargetFrame = PanelScreenFrame(x: -208, y: 956, width: 1920, height: 320)

        expectFalse(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .bottom,
            targetFrame: historyTargetFrame,
            screenFrames: [builtIn, externalAbove]
        ))
        expectTrue(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .right,
            targetFrame: PanelScreenFrame(x: 1212, y: 956, width: 500, height: 1080),
            screenFrames: [builtIn, externalAbove]
        ))
    }

    private static func drawerSlideSupportsClearEdgesInEveryDirection() {
        let screen = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)

        expectTrue(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .bottom,
            targetFrame: PanelScreenFrame(x: 0, y: 0, width: 1440, height: 300),
            screenFrames: [screen]
        ))
        expectTrue(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .right,
            targetFrame: PanelScreenFrame(x: 1000, y: 0, width: 440, height: 900),
            screenFrames: [screen]
        ))
    }

    private static func drawerSlideFallsBackToFadeForAdjacentScreens() {
        let main = PanelScreenFrame(x: 0, y: 0, width: 1440, height: 900)
        let below = PanelScreenFrame(x: 0, y: -1080, width: 1920, height: 1080)
        let right = PanelScreenFrame(x: 1440, y: 0, width: 1920, height: 1080)
        let left = PanelScreenFrame(x: -1920, y: 0, width: 1920, height: 1080)

        expectFalse(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .bottom,
            targetFrame: PanelScreenFrame(x: 0, y: 0, width: 1440, height: 300),
            screenFrames: [main, below]
        ))
        expectFalse(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .right,
            targetFrame: PanelScreenFrame(x: 1000, y: 0, width: 440, height: 900),
            screenFrames: [main, right]
        ))
        expectFalse(DrawerAnimationPolicy.canUseOffscreenSlide(
            edge: .right,
            targetFrame: PanelScreenFrame(x: -440, y: 0, width: 440, height: 1080),
            screenFrames: [left, main]
        ))
    }

    private static func defaultHotKeysPreserveExistingModifierEncoding() {
        expectEqual(HotKey.historyDefault.modifierFlags, 0x0000_0800 | 0x0008_0000)
        expectEqual(HotKey.todoDefault.modifierFlags, 0x0000_0800 | 0x0008_0000)
        expectEqual(HotKey.collageDefault.modifierFlags, 0x0000_0800 | 0x0008_0000)
        expectEqual(HotKey.collageDefault.keyCode, 35)
        expectEqual(HotKey.screenshotDefault.modifierFlags, 0x0000_0800 | 0x0008_0000)
        expectEqual(HotKey.screenshotDefault.keyCode, 1)
        expectEqual(HotKey.pinDefault.keyCode, 35)
        expectEqual(HotKey.pinDefault.modifierFlags, 0x0010_0000)
        expectEqual(HotKey.copyDefault.keyCode, 8)
        expectEqual(HotKey.copyDefault.modifierFlags, 0x0010_0000)
        expectEqual(HotKey.previousScreenshotRegionDefault.keyCode, 43)
        expectEqual(HotKey.previousScreenshotRegionDefault.modifierFlags, 0)
        expectEqual(HotKey.nextScreenshotRegionDefault.keyCode, 47)
        expectEqual(HotKey.nextScreenshotRegionDefault.modifierFlags, 0)
        // Matching normalizes to command/option/control/shift bits.
        expectTrue(HotKey.pinDefault.matches(keyCode: 35, modifierFlags: 0x0010_0000))
        expectFalse(HotKey.pinDefault.matches(keyCode: 35, modifierFlags: 0x0010_0000 | 0x0002_0000))
        expectTrue(HotKey.copyDefault.matches(keyCode: 8, modifierFlags: 0x0010_0000))
        expectTrue(HotKey.previousScreenshotRegionDefault.matches(keyCode: 43, modifierFlags: 0))
        expectTrue(HotKey.nextScreenshotRegionDefault.matches(keyCode: 47, modifierFlags: 0))
    }

    private static func historyItemHotKeysDefaultAndPersist() {
        let defaults = HotKey.historyItemDefaults
        expectEqual(defaults.map(\.keyCode), [18, 19, 20, 21, 23])
        expectTrue(defaults.allSatisfy { $0.modifierFlags == 0x0010_0000 })
        expectEqual(Array(AppSettings().quickActions.prefix(5)).map(\.hotKey), defaults)

        let missingFieldJSON = Data(#"{"retentionDays":30}"#.utf8)
        do {
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: missingFieldJSON)
            expectEqual(decoded.historyItemHotKeys, defaults)
            expectEqual(Array(decoded.domainSettings.quickActions.prefix(5)).map(\.hotKey), defaults)
        } catch {
            expectTrue(false, "PersistentSettings should default missing history item hotkeys")
        }

        let custom = [30, 31, 32, 33, 34].map {
            HotKey(keyCode: UInt32($0), modifierFlags: 0x0008_0000)
        }
        do {
            let data = try JSONEncoder().encode(
                PersistentSettings(settings: AppSettings(quickActions: QuickActionBinding.migrating(history: custom, favorites: [])))
            )
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(Array(decoded.domainSettings.quickActions.prefix(5)).map(\.hotKey), custom)
        } catch {
            expectTrue(false, "History item hotkeys should survive settings round-trip")
        }

        let partial = HotKey.normalizedHistoryItemHotKeys([custom[0]])
        expectEqual(partial.count, 5)
        expectEqual(partial[0], custom[0])
        expectEqual(Array(partial.dropFirst()), Array(defaults.dropFirst()))
    }

    private static func functionKeysWorkWithoutModifiers() {
        expectEqual(HotKey.functionKeyCodes.count, 20)
        expectEqual(Set(HotKey.functionKeyCodes).count, 20, "F1–F20 键码不应重复")
        expectTrue(HotKey.isFunctionKey(122), "F1 可以单独作为快捷键")
        expectTrue(HotKey.isFunctionKey(111), "F12 可以单独作为快捷键")
        expectFalse(HotKey.isFunctionKey(0), "字母键必须带修饰键")
        expectFalse(HotKey.isFunctionKey(18), "数字键必须带修饰键")
        expectFalse(HotKey.isFunctionKey(43), "标点不属于功能键")

        let f1 = HotKey(keyCode: 122, modifierFlags: 0)
        // 按下功能键时事件带 fn 标志（0x800000），匹配时应忽略。
        expectTrue(f1.matches(keyCode: 122, modifierFlags: 0x0080_0000))
        expectFalse(f1.matches(keyCode: 122, modifierFlags: 0x0010_0000), "⌘F1 不应触发单键 F1")
        expectTrue(f1.conflicts(with: HotKey(keyCode: 122, modifierFlags: 0)))
        expectFalse(f1.conflicts(with: HotKey(keyCode: 122, modifierFlags: 0x0008_0000)))
    }

    private static func hotKeyComparisonUsesNormalizedModifiers() {
        let base = HotKey(keyCode: 10, modifierFlags: 0x0010_0000)
        let withDeviceBits = HotKey(keyCode: 10, modifierFlags: 0x0010_0000 | 0x8000_0000)
        expectEqual(base.normalizedModifierFlags, withDeviceBits.normalizedModifierFlags)
        expectFalse(HotKeyConflictPolicy.areDistinct([base, withDeviceBits]))
    }

    private static func allConfiguredHotKeysRejectEveryPairwiseConflict() {
        let distinct = (0..<14).map {
            HotKey(keyCode: UInt32(20 + $0), modifierFlags: 0x0010_0000)
        }
        expectTrue(HotKeyConflictPolicy.areDistinct(distinct))
        for first in distinct.indices {
            for second in distinct.indices where first < second {
                var conflicting = distinct
                conflicting[second] = conflicting[first]
                expectFalse(
                    HotKeyConflictPolicy.areDistinct(conflicting),
                    "hotkey pair \(first),\(second) should conflict"
                )
            }
        }
    }

    private static func historyItemHotKeysYieldToScreenshotOnLoadCollision() {
        let screenshot = HotKey(keyCode: 18, modifierFlags: 0x0010_0000) // ⌘1
        let defaults = HotKey.historyItemDefaults
        expectEqual(defaults[0], screenshot)

        let loaded = HotKeyAssignmentSet(
            history: .historyDefault,
            todo: .todoDefault,
            collage: .collageDefault,
            screenshot: screenshot,
            ocrScreenshot: .ocrScreenshotDefault,
            pin: .pinDefault,
            copy: .copyDefault,
            previousScreenshotRegion: .previousScreenshotRegionDefault,
            nextScreenshotRegion: .nextScreenshotRegionDefault,
            quickActions: QuickActionBinding.defaults
        )
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(loaded)
        expectEqual(sanitized.set.screenshot, screenshot)
        expectEqual(sanitized.set.quickActions[0].hotKey, .unset)
        expectTrue(sanitized.cleared.contains(.quickAction(loaded.quickActions[0].id)))

        let clean = HotKeyAssignmentPolicy.sanitizeLoaded(fixtureAssignmentSet())
        expectTrue(clean.cleared.isEmpty)
        expectEqual(clean.set.quickActions, QuickActionBinding.defaults)
    }

    private static func fixtureAssignmentSet() -> HotKeyAssignmentSet {
        HotKeyAssignmentSet(
            history: .historyDefault,
            todo: .todoDefault,
            collage: .collageDefault,
            screenshot: .screenshotDefault,
            ocrScreenshot: .ocrScreenshotDefault,
            pin: .pinDefault,
            copy: .copyDefault,
            previousScreenshotRegion: .previousScreenshotRegionDefault,
            nextScreenshotRegion: .nextScreenshotRegionDefault,
            quickActions: QuickActionBinding.defaults
        )
    }

    private static func hotKeyAssignmentKeepsCurrentAndClearsConflict() {
        let command1 = HotKey(keyCode: 18, modifierFlags: 0x0010_0000)
        let set = fixtureAssignmentSet()
        let result = HotKeyAssignmentPolicy.assign(command1, to: .screenshot, in: set)
        expectFalse(result.rejected)
        expectEqual(result.set.screenshot, command1)
        expectEqual(result.set.quickActions[0].hotKey, .unset)
        expectEqual(result.cleared, [.quickAction(set.quickActions[0].id)])
    }

    private static func hotKeyAssignmentRejectsStealingScreenshot() {
        var set = fixtureAssignmentSet()
        set.screenshot = HotKey(keyCode: 18, modifierFlags: 0x0010_0000)
        set.quickActions[0].hotKey = .unset
        let result = HotKeyAssignmentPolicy.assign(set.screenshot, to: .quickAction(set.quickActions[0].id), in: set)
        expectTrue(result.rejected)
        expectEqual(result.blockedBy, .screenshot)
        expectEqual(result.set.screenshot, set.screenshot)
        expectEqual(result.set.quickActions[0].hotKey, .unset)
    }

    private static func unsetHotKeysAreDistinctAndDoNotMatch() {
        expectTrue(HotKeyConflictPolicy.areDistinct([.unset, .unset, .screenshotDefault]))
        expectFalse(HotKey.unset.isAssigned)
        expectFalse(HotKey.unset.matches(keyCode: 0, modifierFlags: 0))
        expectFalse(HotKey.unset.conflicts(with: .unset))
    }

    private static func collageHotKeyDefaultsAndDecodesWhenMissing() {
        expectEqual(AppSettings().collageHotKey, .collageDefault)

        let json = Data(#"{"retentionDays":30}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: json)
            expectEqual(settings.collageHotKey, .collageDefault)
            expectEqual(settings.domainSettings.collageHotKey, .collageDefault)
            expectEqual(settings.pinHotKey, .pinDefault)
            expectEqual(settings.copyHotKey, .copyDefault)
        } catch {
            expectTrue(false, "PersistentSettings should decode without collageHotKey field")
        }
    }

    private static func screenshotHotKeyAndStyleDefaultsAndDecodesWhenMissing() {
        expectEqual(AppSettings().screenshotHotKey, .screenshotDefault)
        expectEqual(AppSettings().ocrScreenshotHotKey, .ocrScreenshotDefault)
        expectEqual(AppSettings().pinHotKey, .pinDefault)
        expectEqual(AppSettings().copyHotKey, .copyDefault)
        expectEqual(AppSettings().previousScreenshotRegionHotKey, .previousScreenshotRegionDefault)
        expectEqual(AppSettings().nextScreenshotRegionHotKey, .nextScreenshotRegionDefault)
        expectEqual(AppSettings().recentScreenshotRegions, .empty)
        expectFalse(AppSettings().rememberScreenshotScreen)
        expectEqual(AppSettings().pickedColorFormat, .hex)
        expectEqual(AppSettings().screenshotStyle, .default)
        expectFalse(AppSettings().screenshotStyle.shadowEnabled)
        expectEqual(AppSettings().screenshotStyle.cornerRadius, 0)
        expectEqual(AppSettings().screenshotStyle.strokeWidthNormalized, ScreenshotStyle.defaultStrokeWidthNormalized)
        expectEqual(AppSettings().screenshotStyle.textFontNormalized, ScreenshotStyle.defaultTextFontNormalized)
        expectEqual(AppSettings().screenshotStyle.mosaicBlockSize, ScreenshotStyle.defaultMosaicBlockSize)
        expectFalse(AppSettings().screenshotStyle.numberedTextEnabled)
        expectTrue(AppSettings().screenshotStyle.renumberNumberedTextOnDelete)

        let json = Data(#"{"retentionDays":30}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: json)
            expectEqual(settings.screenshotHotKey, .screenshotDefault)
            expectEqual(settings.ocrScreenshotHotKey, .ocrScreenshotDefault)
            expectEqual(settings.pinHotKey, .pinDefault)
            expectEqual(settings.copyHotKey, .copyDefault)
            expectEqual(settings.previousScreenshotRegionHotKey, .previousScreenshotRegionDefault)
            expectEqual(settings.nextScreenshotRegionHotKey, .nextScreenshotRegionDefault)
            expectEqual(settings.recentScreenshotRegions, .empty)
            expectFalse(settings.rememberScreenshotScreen)
            expectEqual(settings.pickedColorFormat, .hex)
            expectEqual(settings.screenshotStyle, .default)
            expectEqual(settings.domainSettings.screenshotHotKey, .screenshotDefault)
            expectEqual(settings.domainSettings.ocrScreenshotHotKey, .ocrScreenshotDefault)
            expectEqual(settings.domainSettings.pinHotKey, .pinDefault)
            expectEqual(settings.domainSettings.screenshotStyle.cornerRadius, 0)
            expectEqual(
                settings.domainSettings.screenshotStyle.strokeWidthNormalized,
                ScreenshotStyle.defaultStrokeWidthNormalized
            )
        } catch {
            expectTrue(false, "PersistentSettings should decode without screenshot fields")
        }

        do {
            var custom = AppSettings()
            custom.ocrScreenshotHotKey = HotKey(keyCode: 18, modifierFlags: 0x0010_0000)
            let data = try JSONEncoder().encode(PersistentSettings(settings: custom))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.domainSettings.ocrScreenshotHotKey, custom.ocrScreenshotHotKey)
        } catch {
            expectTrue(false, "OCR screenshot hotkey should survive settings round-trip")
        }

        // Persisted annotation tool prefs survive encode/decode.
        let styled = ScreenshotStyle(
            strokeWidthNormalized: 0.03,
            textFontNormalized: 0.05,
            mosaicBlockSize: 22,
            numberedTextEnabled: true,
            renumberNumberedTextOnDelete: false
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        do {
            let data = try encoder.encode(styled)
            let decoded = try decoder.decode(ScreenshotStyle.self, from: data)
            expectEqual(decoded.strokeWidthNormalized, 0.03)
            expectEqual(decoded.textFontNormalized, 0.05)
            expectEqual(decoded.mosaicBlockSize, 22)
            expectTrue(decoded.numberedTextEnabled)
            expectFalse(decoded.renumberNumberedTextOnDelete)
        } catch {
            expectTrue(false, "ScreenshotStyle should round-trip annotation prefs")
        }

        do {
            let legacyStyle = try decoder.decode(ScreenshotStyle.self, from: Data("{}".utf8))
            expectEqual(legacyStyle.mosaicBlockSize, ScreenshotStyle.defaultMosaicBlockSize)
            expectFalse(legacyStyle.numberedTextEnabled)
            expectTrue(legacyStyle.renumberNumberedTextOnDelete)
        } catch {
            expectTrue(false, "ScreenshotStyle should default a missing mosaic size")
        }

        do {
            var custom = AppSettings()
            custom.rememberScreenshotScreen = true
            let data = try JSONEncoder().encode(PersistentSettings(settings: custom))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectTrue(decoded.rememberScreenshotScreen)
            expectTrue(decoded.domainSettings.rememberScreenshotScreen)
        } catch {
            expectTrue(false, "remember-screen setting should survive settings round-trip")
        }
        expectEqual(
            ScreenshotStyle(mosaicBlockSize: 0).mosaicBlockSize,
            ScreenshotStyle.mosaicBlockSizeRange.lowerBound
        )
        expectEqual(
            ScreenshotStyle(mosaicBlockSize: 100).mosaicBlockSize,
            ScreenshotStyle.mosaicBlockSizeRange.upperBound
        )
    }

    private static func screenshotPanelActionHotKeysDefaultsMigrationAndPolicies() {
        let defaults = AppSettings()
        expectEqual(defaults.screenshotSaveHotKey, HotKey(keyCode: 1, modifierFlags: 0x0010_0000)) // ⌘S
        expectEqual(defaults.screenshotLongCaptureHotKey, HotKey(keyCode: 1, modifierFlags: 0)) // S
        expectEqual(defaults.screenshotOCRHotKey, HotKey(keyCode: 31, modifierFlags: 0)) // O
        expectEqual(defaults.screenshotRecordHotKey, HotKey(keyCode: 15, modifierFlags: 0)) // R
        expectEqual(defaults.screenshotColorPickerHotKey, HotKey(keyCode: 8, modifierFlags: 0)) // C

        // All default hotkeys across AppSettings must be pairwise distinct.
        let defaultSet = HotKeyAssignmentSet.from(settings: defaults)
        let allDefaultKeys = defaultSet.allSlots.map { defaultSet.hotKey(for: $0) }
        expectTrue(HotKeyConflictPolicy.areDistinct(allDefaultKeys), "All default AppSettings hotkeys should be distinct")
        expectTrue(HotKeyAssignmentPolicy.sanitizeLoaded(defaultSet).cleared.isEmpty)

        // Legacy settings.json missing the 5 new fields decodes to defaults.
        do {
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"retentionDays":30}"#.utf8))
            expectEqual(decoded.screenshotSaveHotKey, .screenshotSaveDefault)
            expectEqual(decoded.screenshotLongCaptureHotKey, .screenshotLongCaptureDefault)
            expectEqual(decoded.screenshotOCRHotKey, .screenshotOCRDefault)
            expectEqual(decoded.screenshotRecordHotKey, .screenshotRecordDefault)
            expectEqual(decoded.screenshotColorPickerHotKey, .screenshotColorPickerDefault)
            expectEqual(decoded.domainSettings.screenshotSaveHotKey, .screenshotSaveDefault)
            expectEqual(decoded.domainSettings.screenshotLongCaptureHotKey, .screenshotLongCaptureDefault)
            expectEqual(decoded.domainSettings.screenshotOCRHotKey, .screenshotOCRDefault)
            expectEqual(decoded.domainSettings.screenshotRecordHotKey, .screenshotRecordDefault)
            expectEqual(decoded.domainSettings.screenshotColorPickerHotKey, .screenshotColorPickerDefault)
        } catch {
            expectTrue(false, "PersistentSettings should decode missing screenshot action hotkeys to defaults")
        }

        // Custom and .unset values round-trip cleanly.
        do {
            var custom = AppSettings()
            custom.screenshotSaveHotKey = HotKey(keyCode: 1, modifierFlags: 0x0010_0000 | 0x0002_0000) // ⇧⌘S
            custom.screenshotLongCaptureHotKey = .unset
            custom.screenshotOCRHotKey = HotKey(keyCode: 31, modifierFlags: 0x0010_0000) // ⌘O
            custom.screenshotRecordHotKey = .unset
            custom.screenshotColorPickerHotKey = HotKey(keyCode: 3, modifierFlags: 0) // F
            let encoded = try JSONEncoder().encode(PersistentSettings(settings: custom))
            let restored = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
            expectEqual(restored.screenshotSaveHotKey, custom.screenshotSaveHotKey)
            expectEqual(restored.screenshotLongCaptureHotKey, .unset)
            expectEqual(restored.screenshotOCRHotKey, custom.screenshotOCRHotKey)
            expectEqual(restored.screenshotRecordHotKey, .unset)
            expectEqual(restored.screenshotColorPickerHotKey, custom.screenshotColorPickerHotKey)
        } catch {
            expectTrue(false, "Custom and unset screenshot action hotkeys should round-trip")
        }

        // Upgrade safety: if an existing slot already uses ⌘S, sanitizeLoaded preserves the existing slot
        // and clears .screenshotSave rather than wiping the user's pre-existing binding.
        var upgrading = HotKeyAssignmentSet.from(settings: defaults)
        upgrading.favorite = .screenshotSaveDefault // ⌘S already bound to favorite
        let sanitizedUpgrade = HotKeyAssignmentPolicy.sanitizeLoaded(upgrading)
        expectEqual(sanitizedUpgrade.set.favorite, .screenshotSaveDefault)
        expectEqual(sanitizedUpgrade.set.screenshotSave, .unset)
        expectEqual(sanitizedUpgrade.cleared, [.screenshotSave])

        // Protected .screenshot cannot be stolen by any new screenshot panel slot.
        let stealAttempt = HotKeyAssignmentPolicy.assign(
            defaultSet.screenshot,
            to: .screenshotSave,
            in: defaultSet
        )
        expectTrue(stealAttempt.rejected)
        expectEqual(stealAttempt.blockedBy, .screenshot)
        expectEqual(stealAttempt.set.screenshot, defaultSet.screenshot)

        // HotKey.matches distinguishes S / ⌘S / ⌥⌘S and C / ⌘C exactly.
        let cmdBit: UInt = 0x0010_0000
        let optBit: UInt = 0x0008_0000
        expectTrue(HotKey.screenshotLongCaptureDefault.matches(keyCode: 1, modifierFlags: 0))
        expectFalse(HotKey.screenshotLongCaptureDefault.matches(keyCode: 1, modifierFlags: cmdBit))
        expectFalse(HotKey.screenshotLongCaptureDefault.matches(keyCode: 1, modifierFlags: cmdBit | optBit))

        expectTrue(HotKey.screenshotSaveDefault.matches(keyCode: 1, modifierFlags: cmdBit))
        expectFalse(HotKey.screenshotSaveDefault.matches(keyCode: 1, modifierFlags: 0))
        expectFalse(HotKey.screenshotSaveDefault.matches(keyCode: 1, modifierFlags: cmdBit | optBit))

        let optionCommandS = HotKey(keyCode: 1, modifierFlags: 0x0010_0000 | 0x0008_0000)
        expectTrue(optionCommandS.matches(keyCode: 1, modifierFlags: cmdBit | optBit))
        expectFalse(optionCommandS.matches(keyCode: 1, modifierFlags: cmdBit))
        expectFalse(optionCommandS.matches(keyCode: 1, modifierFlags: 0))

        expectTrue(HotKey.screenshotColorPickerDefault.matches(keyCode: 8, modifierFlags: 0))
        expectFalse(HotKey.screenshotColorPickerDefault.matches(keyCode: 8, modifierFlags: cmdBit))
        expectTrue(HotKey.copyDefault.matches(keyCode: 8, modifierFlags: cmdBit))
        expectFalse(HotKey.copyDefault.matches(keyCode: 8, modifierFlags: 0))

        // AppSettingsChange reports hotKeysChanged == true when any of the 5 new hotkeys changes.
        let keyPaths: [WritableKeyPath<AppSettings, HotKey>] = [
            \.screenshotSaveHotKey,
            \.screenshotLongCaptureHotKey,
            \.screenshotOCRHotKey,
            \.screenshotRecordHotKey,
            \.screenshotColorPickerHotKey
        ]
        for keyPath in keyPaths {
            var modified = defaults
            modified[keyPath: keyPath] = .unset
            let change = AppSettingsChange(previous: defaults, next: modified)
            expectTrue(change.hotKeysChanged)
        }
    }

    private static func screenshotDirectModeAndTranslateHotKeysDefaultsPersistenceAndConflicts() throws {
        let defaults = AppSettings()
        expectEqual(defaults.translateScreenshotHotKey, .unset)
        expectEqual(defaults.recordScreenshotHotKey, .unset)
        expectEqual(defaults.screenshotTranslateHotKey, HotKey(keyCode: 17, modifierFlags: 0)) // T

        expectEqual(HotKeySlot.translateScreenshot.scope, .global)
        expectEqual(HotKeySlot.recordScreenshot.scope, .global)
        expectEqual(HotKeySlot.screenshotTranslate.scope, .screenshotPanel)

        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(HotKeySlot.translateScreenshot.settingsTitle, "Screenshot Translate")
            expectEqual(HotKeySlot.recordScreenshot.settingsTitle, "Screenshot Record")
            expectEqual(HotKeySlot.screenshotTranslate.settingsTitle, "Translate Text")
        }
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(HotKeySlot.translateScreenshot.settingsTitle, "截图翻译")
            expectEqual(HotKeySlot.screenshotTranslate.settingsTitle, "翻译选区文字")
        }

        // Older config missing all 3 fields decodes to defaults cleanly.
        let legacyDecoded = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"retentionDays":30}"#.utf8))
        expectEqual(legacyDecoded.translateScreenshotHotKey, .unset)
        expectEqual(legacyDecoded.recordScreenshotHotKey, .unset)
        expectEqual(legacyDecoded.screenshotTranslateHotKey, .screenshotTranslateDefault)
        expectEqual(legacyDecoded.domainSettings.translateScreenshotHotKey, .unset)
        expectEqual(legacyDecoded.domainSettings.recordScreenshotHotKey, .unset)
        expectEqual(legacyDecoded.domainSettings.screenshotTranslateHotKey, .screenshotTranslateDefault)

        // Exact cross-platform JSON keys & round-trip (custom + unset).
        var custom = AppSettings()
        custom.translateScreenshotHotKey = HotKey(keyCode: 17, modifierFlags: 0x0008_0000 | 0x0010_0000 | 0x0002_0000) // ⇧⌥⌘T
        custom.recordScreenshotHotKey = HotKey(keyCode: 15, modifierFlags: 0x0008_0000 | 0x0010_0000) // ⌥⌘R
        custom.screenshotTranslateHotKey = .unset

        let encoded = try JSONEncoder().encode(PersistentSettings(settings: custom))
        let jsonObject = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        expectTrue(jsonObject?["translateScreenshotHotKey"] != nil)
        expectTrue(jsonObject?["recordScreenshotHotKey"] != nil)
        expectTrue(jsonObject?["screenshotTranslateHotKey"] != nil)

        let restored = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(restored.translateScreenshotHotKey, custom.translateScreenshotHotKey)
        expectEqual(restored.recordScreenshotHotKey, custom.recordScreenshotHotKey)
        expectEqual(restored.screenshotTranslateHotKey, .unset)

        // AppSettingsChange flags hotKeysChanged for all 3 hotkeys.
        for keyPath in [
            \AppSettings.translateScreenshotHotKey,
            \AppSettings.recordScreenshotHotKey,
            \AppSettings.screenshotTranslateHotKey
        ] {
            var mutated = defaults
            mutated[keyPath: keyPath] = HotKey(keyCode: 4, modifierFlags: 0x0010_0000)
            expectTrue(AppSettingsChange(previous: defaults, next: mutated).hotKeysChanged)
        }

        // Conflict resolution: assigning onto an occupied slot clears the old owner; protected .screenshot cannot be stolen.
        let defaultSet = HotKeyAssignmentSet.from(settings: defaults)
        expectTrue(HotKeyAssignmentPolicy.sanitizeLoaded(defaultSet).cleared.isEmpty)

        let stealScreenshot = HotKeyAssignmentPolicy.assign(
            defaultSet.screenshot,
            to: .translateScreenshot,
            in: defaultSet
        )
        expectTrue(stealScreenshot.rejected)
        expectEqual(stealScreenshot.blockedBy, .screenshot)

        let stealForRecord = HotKeyAssignmentPolicy.assign(
            defaultSet.screenshot,
            to: .recordScreenshot,
            in: defaultSet
        )
        expectTrue(stealForRecord.rejected)
        expectEqual(stealForRecord.blockedBy, .screenshot)

        let overrideTodo = HotKeyAssignmentPolicy.assign(
            defaultSet.todo,
            to: .translateScreenshot,
            in: defaultSet
        )
        expectFalse(overrideTodo.rejected)
        expectEqual(overrideTodo.cleared, [.todo])
        expectEqual(overrideTodo.set.translateScreenshot, defaultSet.todo)
        expectEqual(overrideTodo.set.todo, .unset)

        let overrideOCRPanel = HotKeyAssignmentPolicy.assign(
            defaultSet.screenshotOCR,
            to: .screenshotTranslate,
            in: defaultSet
        )
        expectFalse(overrideOCRPanel.rejected)
        expectEqual(overrideOCRPanel.cleared, [.screenshotOCR])
        expectEqual(overrideOCRPanel.set.screenshotTranslate, defaultSet.screenshotOCR)
        expectEqual(overrideOCRPanel.set.screenshotOCR, .unset)

        // Upgrade safety: pre-existing T binding on screenshotRecord is kept while screenshotTranslate is cleared.
        var upgrading = defaultSet
        upgrading.screenshotRecord = .screenshotTranslateDefault
        let sanitizedUpgrade = HotKeyAssignmentPolicy.sanitizeLoaded(upgrading)
        expectEqual(sanitizedUpgrade.set.screenshotRecord, .screenshotTranslateDefault)
        expectEqual(sanitizedUpgrade.set.screenshotTranslate, .unset)
        expectEqual(sanitizedUpgrade.cleared, [.screenshotTranslate])
    }

    private static func screenshotRegionMemoryAndPickedColorFormatting() {
        var memory = ScreenshotRegionMemory.empty
        let a = ScreenshotRect(x: 10, y: 20, width: 100, height: 80)
        let b = ScreenshotRect(x: 30, y: 40, width: 120, height: 90)
        let c = ScreenshotRect(x: 50, y: 60, width: 140, height: 100)
        let d = ScreenshotRect(x: 70, y: 80, width: 160, height: 110)
        let e = ScreenshotRect(x: 90, y: 100, width: 180, height: 120)
        let f = ScreenshotRect(x: 110, y: 120, width: 200, height: 130)

        memory.remember(a)
        memory.remember(b)
        memory.remember(a) // move to front, no duplicate
        expectEqual(memory.regions.count, 2)
        expectEqual(memory.regions[0], a)
        expectEqual(memory.regions[1], b)

        memory.remember(c)
        memory.remember(d)
        memory.remember(e)
        memory.remember(f)
        expectEqual(memory.regions.count, ScreenshotRegionMemory.capacity)
        expectEqual(memory.regions[0], f)
        expectFalse(memory.regions.contains(b))

        var index = -1
        expectEqual(memory.cycle(from: &index, delta: 1), f)
        expectEqual(index, 0)
        expectEqual(memory.cycle(from: &index, delta: 1)?.x, memory.regions[1].x)
        expectEqual(index, 1)
        index = -1
        expectEqual(memory.cycle(from: &index, delta: -1), memory.regions[memory.regions.count - 1])
        expectEqual(index, memory.regions.count - 1)
        // Wrap from oldest with next.
        expectEqual(memory.cycle(from: &index, delta: 1), f)
        expectEqual(index, 0)

        let annotation = ScreenshotAnnotation(
            kind: .rectangle,
            startX: 0.1,
            startY: 0.2,
            endX: 0.6,
            endY: 0.7
        )
        var snapshotMemory = ScreenshotRegionMemory(regions: [a, b])
        let activeID = snapshotMemory.entries[0].id
        let snapshot = ScreenshotScreenSnapshot(
            imageFileName: "screen-a.png",
            screenFrame: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            displayUUID: "display-a",
            annotations: [annotation]
        )
        expectNil(snapshotMemory.setSnapshot(snapshot, forEntryID: activeID))
        expectEqual(snapshotMemory.entry(id: activeID)?.snapshot, snapshot)

        let changedSelection = ScreenshotRect(x: 20, y: 30, width: 150, height: 120)
        expectEqual(
            snapshotMemory.updateEntry(
                id: activeID,
                selection: changedSelection,
                annotations: [annotation]
            ),
            []
        )
        expectEqual(snapshotMemory.entry(id: activeID)?.selection, changedSelection)
        var snapshotIndex = -1
        expectEqual(
            snapshotMemory.cycleEntry(from: &snapshotIndex, delta: 1)?.snapshot,
            snapshot
        )

        do {
            let encoded = try JSONEncoder().encode(snapshotMemory)
            let decoded = try JSONDecoder().decode(ScreenshotRegionMemory.self, from: encoded)
            expectEqual(decoded, snapshotMemory)
            let json = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            expectTrue(json?["entries"] != nil)
            expectTrue(json?["regions"] != nil)
        } catch {
            expectTrue(false, "screenshot memory should encode entries and rollback regions")
        }

        do {
            let legacy = Data(#"{"regions":[{"x":10,"y":20,"width":100,"height":80}]}"#.utf8)
            let decoded = try JSONDecoder().decode(ScreenshotRegionMemory.self, from: legacy)
            expectEqual(decoded.regions, [a])
            expectNil(decoded.entries.first?.snapshot)
        } catch {
            expectTrue(false, "legacy region-only memory should decode")
        }

        var missingFileMemory = snapshotMemory
        missingFileMemory.removeSnapshots(fileNames: ["screen-a.png"])
        expectNil(missingFileMemory.entry(id: activeID)?.snapshot)
        expectEqual(missingFileMemory.regions, snapshotMemory.regions)

        expectEqual(snapshotMemory.clearSnapshots(), ["screen-a.png"])
        expectEqual(snapshotMemory.regions, [changedSelection, b])
        expectTrue(snapshotMemory.snapshotFileNames.isEmpty)

        let filledEntries = (0..<ScreenshotRegionMemory.capacity).map { value in
            ScreenshotRegionMemoryEntry(
                selection: ScreenshotRect(
                    x: Double(value * 20),
                    y: 0,
                    width: 100,
                    height: 80
                ),
                snapshot: ScreenshotScreenSnapshot(
                    imageFileName: "screen-\(value).png",
                    screenFrame: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
                    displayUUID: nil,
                    annotations: []
                )
            )
        }
        var evictionMemory = ScreenshotRegionMemory(entries: filledEntries)
        let evicted = evictionMemory.remember(
            ScreenshotRect(x: 500, y: 100, width: 120, height: 90)
        )
        expectEqual(evicted, ["screen-4.png"])
        expectEqual(evictionMemory.entries.count, ScreenshotRegionMemory.capacity)

        let color = PickedColor(r: 170, g: 187, b: 204)
        expectEqual(PickedColorFormatting.string(color, format: .hex), "#AABBCC")
        expectEqual(PickedColorFormatting.string(color, format: .rgb), "rgb(170, 187, 204)")
        expectEqual(PickedColorFormatting.string(color, format: .components), "170, 187, 204")
        expectEqual(PickedColorFormat.hex.next, .rgb)
        expectEqual(PickedColorFormat.rgb.next, .components)
        expectEqual(PickedColorFormat.components.next, .hex)

        expectEqual(PickedColorParsing.parse("#AABBCC"), color)
        expectEqual(PickedColorParsing.parse("#abc"), PickedColor(r: 170, g: 187, b: 204))
        expectEqual(PickedColorParsing.parse("rgb(170, 187, 204)"), color)
        expectEqual(PickedColorParsing.parse("170, 187, 204"), color)
        expectEqual(PickedColorParsing.parse("  #ff0000  "), PickedColor(r: 255, g: 0, b: 0))
        expectNil(PickedColorParsing.parse("hello"))
        expectNil(PickedColorParsing.parse("not a color #ff0000 trailing"))
        expectTrue(PickedColorParsing.prefersDarkForeground(PickedColor(r: 255, g: 255, b: 255)))
        expectFalse(PickedColorParsing.prefersDarkForeground(PickedColor(r: 0, g: 0, b: 0)))

        // Tiny invalid rect ignored.
        var empty = ScreenshotRegionMemory.empty
        empty.remember(ScreenshotRect(x: 0, y: 0, width: 2, height: 2))
        expectEqual(empty.regions.count, 0)
    }

    private static func pickedColorSamplingConvertsToSRGBAndIgnoresDimOverlay() {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

        let red = makeSolidImage(r: 255, g: 0, b: 0, colorSpace: srgb)
        expectEqual(PickedColorSampling.samplePixel(from: red, x: 0, y: 0), PickedColor(r: 255, g: 0, b: 0))

        let srgbBlack = makeSolidImage(r: 0, g: 0, b: 0, colorSpace: srgb)
        expectEqual(
            PickedColorSampling.samplePixel(from: srgbBlack, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "sRGB RGBA encoded black must stay #000000"
        )
        let srgbNearBlack = makeSolidImage(r: 1, g: 1, b: 1, colorSpace: srgb)
        expectEqual(
            PickedColorSampling.samplePixel(from: srgbNearBlack, x: 0, y: 0),
            PickedColor(r: 1, g: 1, b: 1),
            "sRGB RGBA #010101 must not snap to #000000"
        )

        let white = makeSolidImage(r: 255, g: 255, b: 255, colorSpace: srgb)
        expectEqual(PickedColorSampling.samplePixel(from: white, x: 0, y: 0), PickedColor(r: 255, g: 255, b: 255))

        // Non-8-bit fallback must preserve the component bytes. In particular,
        // 0x8000 must remain mid-gray instead of being byte-swapped to 0x0080.
        let sixteenBitBlack = make16BitImage(value: 0, colorSpace: srgb)
        expectEqual(
            PickedColorSampling.samplePixel(from: sixteenBitBlack, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "16-bit encoded black must stay #000000"
        )
        let sixteenBitP3Black = make16BitImage(value: 0, colorSpace: p3)
        expectEqual(
            PickedColorSampling.samplePixel(from: sixteenBitP3Black, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "16-bit P3 encoded black must stay #000000"
        )
        let sixteenBitMid = make16BitImage(value: 32_768, colorSpace: srgb)
        expectColorNear(
            PickedColorSampling.samplePixel(from: sixteenBitMid, x: 0, y: 0),
            r: 128,
            g: 128,
            b: 128,
            slack: 1,
            "16-bit midpoint must not be byte-swapped"
        )
        let sixteenBitBig = makeRaw16BitImage(
            bytes: [128, 0, 128, 0, 128, 0, 255, 255],
            colorSpace: srgb,
            byteOrder: .byteOrder16Big
        )
        expectColorNear(
            PickedColorSampling.samplePixel(from: sixteenBitBig, x: 0, y: 0),
            r: 128,
            g: 128,
            b: 128,
            slack: 1,
            "16-bit big-endian midpoint must remain precise"
        )
        let sixteenBitRGB = makeRaw16BitImage(
            bytes: [0, 16, 0, 128, 0, 224, 255, 255],
            colorSpace: srgb,
            byteOrder: .byteOrder16Little
        )
        expectColorNear(
            PickedColorSampling.samplePixel(from: sixteenBitRGB, x: 0, y: 0),
            r: 16,
            g: 128,
            b: 224,
            slack: 1,
            "16-bit little-endian channel order must remain precise"
        )
        let sixteenBitBigRGB = makeRaw16BitImage(
            bytes: [16, 0, 128, 0, 224, 0, 255, 255],
            colorSpace: srgb,
            byteOrder: .byteOrder16Big
        )
        expectColorNear(
            PickedColorSampling.samplePixel(from: sixteenBitBigRGB, x: 0, y: 0),
            r: 16,
            g: 128,
            b: 224,
            slack: 1,
            "16-bit big-endian channel order must remain precise"
        )

        // Display P3 encoding of sRGB #007AFF. Direct buffer reads yield ~#3478F6.
        let p3Blue = makeFilledImage(colorSpace: p3) { context in
            context.setFillColor(CGColor(srgbRed: 0, green: 122 / 255, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        expectColorNear(
            PickedColorSampling.samplePixel(from: p3Blue, x: 0, y: 0),
            r: 0,
            g: 122,
            b: 255,
            slack: 2,
            "P3 capture of sRGB system blue should convert back to #007AFF"
        )

        // SCK 某些系统版本返回的 CGImage 没有 colorSpace；显式传入屏幕 ICC
        // 时仍须从原始编码 (EA,33,23) 精确还原为 sRGB 红色。
        let untaggedDisplayRed = makeSolidImage(r: 234, g: 51, b: 35, colorSpace: srgb)
        expectColorNear(
            PickedColorSampling.samplePixel(
                from: untaggedDisplayRed,
                x: 0,
                y: 0,
                sourceColorSpace: p3
            ),
            r: 255,
            g: 0,
            b: 0,
            slack: 1,
            "screen ICC must be applied even when the capture image is untagged"
        )
        let untagged16DisplayRed = makeRaw16BitImage(
            bytes: [234, 234, 51, 51, 35, 35, 255, 255],
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            byteOrder: .byteOrder16Little
        )
        expectColorNear(
            PickedColorSampling.samplePixel(
                from: untagged16DisplayRed,
                x: 0,
                y: 0,
                sourceColorSpace: p3
            ),
            r: 255,
            g: 0,
            b: 0,
            slack: 1,
            "screen ICC must also apply to an untagged 16-bit image"
        )

        let dimmedRed = makeFilledImage(colorSpace: srgb) { context in
            context.draw(red, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.50))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        expectColorNear(
            PickedColorSampling.samplePixel(from: dimmedRed, x: 0, y: 0),
            r: 127,
            g: 0,
            b: 0,
            slack: 1,
            "50% black overlay over red is ~#7F0000 — sampling the overlay would look like this"
        )
        expectEqual(
            PickedColorSampling.samplePixel(from: red, x: 0, y: 0),
            PickedColor(r: 255, g: 0, b: 0),
            "source capture stays undimmed; the overlay is not in the sample buffer"
        )

        // 2×2, AppKit Y-up screen frame offset from origin.
        let quadrants = makePixelImage(
            width: 2,
            height: 2,
            colorSpace: srgb,
            pixels: [
                (255, 0, 0),
                (0, 255, 0),
                (0, 0, 255),
                (255, 255, 255)
            ]
        )
        let frame = CGRect(x: 100, y: 200, width: 2, height: 2)
        expectEqual(
            PickedColorSampling.sample(from: quadrants, screenFrame: frame, point: CGPoint(x: 100.2, y: 201.8)),
            PickedColor(r: 255, g: 0, b: 0)
        )
        expectEqual(
            PickedColorSampling.sample(from: quadrants, screenFrame: frame, point: CGPoint(x: 101.2, y: 201.8)),
            PickedColor(r: 0, g: 255, b: 0)
        )
        expectEqual(
            PickedColorSampling.sample(from: quadrants, screenFrame: frame, point: CGPoint(x: 100.2, y: 200.2)),
            PickedColor(r: 0, g: 0, b: 255)
        )
        expectEqual(
            PickedColorSampling.sample(from: quadrants, screenFrame: frame, point: CGPoint(x: 101.2, y: 200.2)),
            PickedColor(r: 255, g: 255, b: 255)
        )

        // ScreenCaptureKit stills are sRGB BGRA (premultipliedFirst + little endian).
        let bgraBlack = makeBGRAsRGBImage(r: 0, g: 0, b: 0)
        expectEqual(
            PickedColorSampling.samplePixel(from: bgraBlack, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "sRGB BGRA encoded black must stay #000000"
        )
        let bgraNearBlack = makeBGRAsRGBImage(r: 1, g: 1, b: 1)
        expectEqual(
            PickedColorSampling.samplePixel(from: bgraNearBlack, x: 0, y: 0),
            PickedColor(r: 1, g: 1, b: 1),
            "sRGB BGRA #010101 must not snap to #000000"
        )
        let bgraRed = makeBGRAsRGBImage(r: 255, g: 0, b: 0)
        expectEqual(
            PickedColorSampling.samplePixel(from: bgraRed, x: 0, y: 0),
            PickedColor(r: 255, g: 0, b: 0)
        )
        let bgraBlue = makeBGRAsRGBImage(r: 0, g: 122, b: 255)
        expectEqual(
            PickedColorSampling.samplePixel(from: bgraBlue, x: 0, y: 0),
            PickedColor(r: 0, g: 122, b: 255)
        )
        let littleRGBA = makeLittleRGBAImage(r: 17, g: 34, b: 68)
        expectEqual(
            PickedColorSampling.samplePixel(from: littleRGBA, x: 0, y: 0),
            PickedColor(r: 17, g: 34, b: 68),
            "little-endian RGBA memory (ABGR) must decode without channel reversal"
        )
        let littleRGBX = makeRaw8BitImage(
            bytes: [0, 68, 34, 17],
            colorSpace: srgb,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.noneSkipLast.rawValue
        )
        expectEqual(
            PickedColorSampling.samplePixel(from: littleRGBX, x: 0, y: 0),
            PickedColor(r: 17, g: 34, b: 68),
            "little-endian RGBX memory (XBGR) must decode without channel reversal"
        )
        let argb = makeRaw8BitImage(
            bytes: [255, 17, 34, 68],
            colorSpace: srgb,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        expectEqual(
            PickedColorSampling.samplePixel(from: argb, x: 0, y: 0),
            PickedColor(r: 17, g: 34, b: 68),
            "big-endian ARGB must decode without channel reversal"
        )
        let defaultARGB = makeRaw8BitImage(
            bytes: [255, 17, 34, 68],
            colorSpace: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        expectEqual(
            PickedColorSampling.samplePixel(from: defaultARGB, x: 0, y: 0),
            PickedColor(r: 17, g: 34, b: 68),
            "default byte-order first-alpha must decode as ARGB"
        )

        // Display P3 (and unnamed display ICC) filled with encoded 0,0,0.
        // ColorSync 8-bit sRGB draw can lift that to (1,1,1); the sampler must not.
        let p3Black = makeSolidImage(r: 0, g: 0, b: 0, colorSpace: p3)
        expectEqual(
            PickedColorSampling.samplePixel(from: p3Black, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "encoded black in a non-sRGB still must convert to #000000"
        )
        let unnamedBlack = makeUnnamedRGBImage(r: 0, g: 0, b: 0)
        expectEqual(
            PickedColorSampling.samplePixel(from: unnamedBlack, x: 0, y: 0),
            PickedColor(r: 0, g: 0, b: 0),
            "encoded black in an unnamed RGB still must stay #000000"
        )

        // Batch region sampling must match per-pixel sampling, clamp out-of-bounds, and keep #000000.
        let regionPixels: [(UInt8, UInt8, UInt8)] = [
            (0, 0, 0), (12, 34, 56), (200, 40, 20),
            (10, 220, 30), (0, 0, 0), (10, 20, 240),
            (255, 255, 255), (120, 120, 120), (0, 0, 0)
        ]
        let p3Region = makePixelImage(width: 3, height: 3, colorSpace: p3, pixels: regionPixels)
        let cornerSample = PickedColorSampling.sampleRegion(from: p3Region, centerX: 0, centerY: 0, radius: 1)
        expectEqual(cornerSample.center, PickedColorSampling.samplePixel(from: p3Region, x: 0, y: 0))
        expectEqual(cornerSample.loupe.count, 9)
        var loupeIdx = 0
        for dy in -1...1 {
            for dx in -1...1 {
                let cx = min(max(0 + dx, 0), 2)
                let cy = min(max(0 + dy, 0), 2)
                expectEqual(
                    cornerSample.loupe[loupeIdx],
                    PickedColorSampling.samplePixel(from: p3Region, x: cx, y: cy)
                )
                loupeIdx += 1
            }
        }
    }

    private static func makeSolidImage(
        r: UInt8,
        g: UInt8,
        b: UInt8,
        colorSpace: CGColorSpace
    ) -> CGImage {
        makePixelImage(width: 1, height: 1, colorSpace: colorSpace, pixels: [(r, g, b)])
    }

    private static func make16BitImage(value: UInt16, colorSpace: CGColorSpace) -> CGImage {
        var data = [UInt16](repeating: value, count: 4)
        data[3] = UInt16.max
        return data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 16,
                bytesPerRow: 8,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder16Little.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return context.makeImage()!
        }
    }

    private static func makeRaw16BitImage(
        bytes: [UInt8],
        colorSpace: CGColorSpace,
        byteOrder: CGBitmapInfo
    ) -> CGImage {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: 1,
            height: 1,
            bitsPerComponent: 16,
            bitsPerPixel: 64,
            bytesPerRow: 8,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(
                rawValue: byteOrder.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    private static func makePixelImage(
        width: Int,
        height: Int,
        colorSpace: CGColorSpace,
        pixels: [(UInt8, UInt8, UInt8)]
    ) -> CGImage {
        expectEqual(pixels.count, width * height)
        var data = [UInt8]()
        data.reserveCapacity(width * height * 4)
        for pixel in pixels {
            data.append(pixel.0)
            data.append(pixel.1)
            data.append(pixel.2)
            data.append(255)
        }
        return data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return context.makeImage()!
        }
    }

    private static func makeBGRAsRGBImage(r: UInt8, g: UInt8, b: UInt8) -> CGImage {
        var data: [UInt8] = [b, g, r, 255]
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: srgb,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            return context.makeImage()!
        }
    }

    private static func makeLittleRGBAImage(r: UInt8, g: UInt8, b: UInt8) -> CGImage {
        // 32Little + last-alpha stores logical RGBA as ABGR in memory.
        var data: [UInt8] = [255, b, g, r]
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: srgb,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return context.makeImage()!
        }
    }

    private static func makeRaw8BitImage(
        bytes: [UInt8],
        colorSpace: CGColorSpace,
        bitmapInfo: UInt32
    ) -> CGImage {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    private static func makeUnnamedRGBImage(r: UInt8, g: UInt8, b: UInt8) -> CGImage {
        var data: [UInt8] = [b, g, r, 255]
        let device = CGColorSpaceCreateDeviceRGB()
        return data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: device,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            return context.makeImage()!
        }
    }

    private static func makeFilledImage(
        colorSpace: CGColorSpace,
        fill: (CGContext) -> Void
    ) -> CGImage {
        let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        fill(context)
        return context.makeImage()!
    }

    private static func expectColorNear(
        _ color: PickedColor?,
        r: Int,
        g: Int,
        b: Int,
        slack: Int,
        _ message: String
    ) {
        guard let color else {
            expectTrue(false, "\(message): expected color, got nil")
            return
        }
        expectTrue(
            abs(color.r - r) <= slack && abs(color.g - g) <= slack && abs(color.b - b) <= slack,
            "\(message): got (\(color.r), \(color.g), \(color.b)), expected (\(r), \(g), \(b)) ±\(slack)"
        )
    }

    private static func screenshotSelectionAndSnapPolicies() {
        let bounds = ScreenshotRect(x: 0, y: 0, width: 1000, height: 800)
        let tiny = ScreenshotRect(x: 10, y: 10, width: 2, height: 2)
        expectFalse(ScreenshotSelectionPolicy.isValidSelection(tiny))

        let ok = ScreenshotSelectionPolicy.rect(from: (10, 20), to: (110, 120), bounds: bounds)
        expectEqual(ok.width, 100)
        expectEqual(ok.height, 100)

        let windows = [
            ScreenshotRect(x: 100, y: 100, width: 200, height: 150),
            ScreenshotRect(x: 400, y: 200, width: 300, height: 250)
        ]
        expectEqual(
            ScreenshotWindowHitTest.windowUnderPoint(x: 150, y: 120, windows: windows)?.x,
            100
        )
        expectNil(ScreenshotWindowHitTest.windowUnderPoint(x: 10, y: 10, windows: windows))

        let proposed = ScreenshotRect(x: 102, y: 98, width: 196, height: 154)
        let snapped = ScreenshotSnapPolicy.snapRect(proposed: proposed, windows: windows, threshold: 8)
        expectEqual(snapped.x, 100)
        expectEqual(snapped.y, 100)
        expectEqual(snapped.width, 200)
        expectEqual(snapped.height, 150)

        let resizeSelection = ScreenshotRect(x: -300, y: 100, width: 200, height: 120)
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -300, y: 220, in: resizeSelection),
            .topLeft
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -100, y: 220, in: resizeSelection),
            .topRight
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -300, y: 100, in: resizeSelection),
            .bottomLeft
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -100, y: 100, in: resizeSelection),
            .bottomRight
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -200, y: 220, in: resizeSelection),
            .top
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -200, y: 100, in: resizeSelection),
            .bottom
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -300, y: 160, in: resizeSelection),
            .left
        )
        expectEqual(
            ScreenshotSelectionResize.handle(atX: -100, y: 160, in: resizeSelection),
            .right
        )
        expectNil(ScreenshotSelectionResize.handle(atX: -200, y: 160, in: resizeSelection))

        let resizeBounds = ScreenshotRect(x: -400, y: 0, width: 500, height: 300)
        let leftResized = ScreenshotSelectionResize.resize(
            resizeSelection,
            handle: .left,
            toX: -350,
            y: 0,
            bounds: resizeBounds
        )
        expectEqual(leftResized.minX, -350)
        expectEqual(leftResized.maxX, resizeSelection.maxX)
        expectEqual(leftResized.minY, resizeSelection.minY)
        expectEqual(leftResized.maxY, resizeSelection.maxY)

        let topRightResized = ScreenshotSelectionResize.resize(
            resizeSelection,
            handle: .topRight,
            toX: 1_000,
            y: 1_000,
            bounds: resizeBounds
        )
        expectEqual(topRightResized.minX, resizeSelection.minX)
        expectEqual(topRightResized.minY, resizeSelection.minY)
        expectEqual(topRightResized.maxX, resizeBounds.maxX)
        expectEqual(topRightResized.maxY, resizeBounds.maxY)

        let minimumClamped = ScreenshotSelectionResize.resize(
            resizeSelection,
            handle: .bottomLeft,
            toX: 1_000,
            y: 1_000,
            bounds: resizeBounds
        )
        expectEqual(minimumClamped.width, ScreenshotSelectionPolicy.minimumSide)
        expectEqual(minimumClamped.height, ScreenshotSelectionPolicy.minimumSide)
        expectEqual(minimumClamped.maxX, resizeSelection.maxX)
        expectEqual(minimumClamped.maxY, resizeSelection.maxY)

        // Corner priority + flush screen-edge inner tolerance (Issue #15).
        let cornerPrioritySelection = ScreenshotRect(x: 100, y: 100, width: 200, height: 120)
        let cornerBounds = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        expectEqual(
            ScreenshotSelectionResize.handle(
                atX: 110,
                y: 215,
                in: cornerPrioritySelection,
                bounds: cornerBounds
            ),
            .topLeft
        )
        // Non-flush bottom edge misses at 10pt inside (edge tolerance = 8).
        expectNil(
            ScreenshotSelectionResize.handle(
                atX: 200,
                y: 110,
                in: cornerPrioritySelection,
                bounds: cornerBounds
            )
        )
        // Full-screen flush bottom edge hits at 10pt inside (screenEdgeTolerance = 12).
        let fullScreenSelection = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        expectEqual(
            ScreenshotSelectionResize.handle(
                atX: 720,
                y: 10,
                in: fullScreenSelection,
                bounds: cornerBounds
            ),
            .bottom
        )
        expectEqual(
            ScreenshotSelectionResize.handle(
                atX: 1430,
                y: 450,
                in: fullScreenSelection,
                bounds: cornerBounds
            ),
            .right
        )

        // Smart 3-tier toolbar placement + fitWidth + manual clamp + size badge avoidance.
        expectEqual(
            ScreenshotToolbarPlacement.fitWidth(
                contentWidth: 740,
                minimumWidth: 720,
                screenWidth: 1920
            ),
            740
        )
        let normalBelow = ScreenshotToolbarPlacement.resolve(
            selection: ScreenshotRect(x: 400, y: 200, width: 400, height: 300),
            previewPadding: 0,
            toolbarWidth: 740,
            toolbarHeight: 92,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(normalBelow.dock, .below)
        expectEqual(normalBelow.frame.minY, 510)

        let flipAbove = ScreenshotToolbarPlacement.resolve(
            selection: ScreenshotRect(x: 400, y: 560, width: 400, height: 300),
            previewPadding: 0,
            toolbarWidth: 740,
            toolbarHeight: 92,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(flipAbove.dock, .above)
        expectEqual(flipAbove.frame.maxY, 550)

        let fullScreenInside = ScreenshotToolbarPlacement.resolve(
            selection: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            previewPadding: 0,
            toolbarWidth: 740,
            toolbarHeight: 92,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(fullScreenInside.dock, .insideBottom)
        expectEqual(fullScreenInside.frame.maxY, 900 - ScreenshotToolbarPlacement.bottomEdgeSafeMargin)
        expectEqual(fullScreenInside.frame.width, 740)

        let manualClamped = ScreenshotToolbarPlacement.resolve(
            selection: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            previewPadding: 0,
            toolbarWidth: 740,
            toolbarHeight: 92,
            canvasWidth: 1440,
            canvasHeight: 900,
            manualCenter: (x: 50, y: 10)
        )
        expectEqual(manualClamped.dock, .manual)
        expectEqual(manualClamped.frame.minX, ScreenshotToolbarPlacement.screenMargin)
        expectEqual(manualClamped.frame.minY, ScreenshotToolbarPlacement.screenMargin)

        let avoidedBadge = ScreenshotToolbarPlacement.sizeBadgeCenter(
            selection: ScreenshotRect(x: 200, y: 160, width: 800, height: 680),
            previewPadding: 0,
            badgeWidth: 90,
            badgeHeight: 22,
            toolbarFrame: ScreenshotRect(x: 230, y: 58, width: 740, height: 92),
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectTrue(avoidedBadge.y >= 160)
        expectTrue(avoidedBadge.x < 300)

        let outsideSelection = ScreenshotRect(x: 400, y: 200, width: 400, height: 300)
        let toolbarBelowRect = ScreenshotRect(x: 230, y: 98, width: 740, height: 92)
        expectFalse(
            ScreenshotToolbarPlacement.shouldDimDuringInteraction(
                toolbarFrame: toolbarBelowRect,
                selection: outsideSelection,
                isInteracting: true
            )
        )
        let toolbarInsideRect = ScreenshotRect(x: 350, y: 26, width: 740, height: 92)
        expectTrue(
            ScreenshotToolbarPlacement.shouldDimDuringInteraction(
                toolbarFrame: toolbarInsideRect,
                selection: fullScreenSelection,
                isInteracting: true
            )
        )
        expectFalse(
            ScreenshotToolbarPlacement.shouldDimDuringInteraction(
                toolbarFrame: toolbarInsideRect,
                selection: fullScreenSelection,
                isInteracting: false
            )
        )

        let mapped = ScreenshotScreenMapping.map(
            ScreenshotRect(x: 360, y: 225, width: 720, height: 450),
            from: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            to: ScreenshotRect(x: -1920, y: 0, width: 1920, height: 1080)
        )
        expectEqual(mapped.x, -1440)
        expectEqual(mapped.y, 270)
        expectEqual(mapped.width, 960)
        expectEqual(mapped.height, 540)
        let mappedBack = ScreenshotScreenMapping.map(
            mapped,
            from: ScreenshotRect(x: -1920, y: 0, width: 1920, height: 1080),
            to: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        )
        expectEqual(mappedBack, ScreenshotRect(x: 360, y: 225, width: 720, height: 450))
    }

    private static func screenshotUIElementPolicyPicksControlsNotText() {
        let window = ScreenshotRect(x: 0, y: 0, width: 1000, height: 800)
        let link = ScreenshotUIElementPolicy.Candidate(
            rect: ScreenshotRect(x: 40, y: 40, width: 120, height: 24),
            role: "AXLink"
        )
        let word = ScreenshotUIElementPolicy.Candidate(
            rect: ScreenshotRect(x: 44, y: 44, width: 40, height: 16),
            role: "AXStaticText"
        )
        let card = ScreenshotUIElementPolicy.Candidate(
            rect: ScreenshotRect(x: 20, y: 20, width: 400, height: 200),
            role: "AXGroup"
        )
        let webArea = ScreenshotUIElementPolicy.Candidate(
            rect: ScreenshotRect(x: 0, y: 0, width: 980, height: 760),
            role: "AXWebArea"
        )

        // Deepest-first: word then link then card. Prefer the link.
        expectEqual(
            ScreenshotUIElementPolicy.pickBestCandidate([word, link, card]),
            link.rect
        )

        // No control: card wins, not the word.
        expectEqual(
            ScreenshotUIElementPolicy.pickBestCandidate([word, card]),
            card.rect
        )

        // Only a near-full-window web area is not a candidate once filtered.
        expectTrue(ScreenshotUIElementPolicy.isWindowSized(webArea.rect, in: window))
        expectNil(ScreenshotUIElementPolicy.pickBestCandidate([]))

        // Only static text: keep the paragraph box.
        expectEqual(
            ScreenshotUIElementPolicy.pickBestCandidate([word]),
            word.rect
        )

        expectTrue(ScreenshotUIElementPolicy.shouldDescend(role: "AXWebArea"))
        expectTrue(ScreenshotUIElementPolicy.shouldDescend(role: "AXGroup"))
        expectFalse(ScreenshotUIElementPolicy.shouldDescend(role: "AXButton"))
        expectFalse(ScreenshotUIElementPolicy.shouldDescend(role: "AXStaticText"))

        expectTrue(ScreenshotUIElementPolicy.hasRemainingBudget(elapsedNanoseconds: 0))
        expectTrue(ScreenshotUIElementPolicy.hasRemainingBudget(elapsedNanoseconds: 119_999_999))
        expectFalse(ScreenshotUIElementPolicy.hasRemainingBudget(elapsedNanoseconds: 120_000_000))

        var candidates: [ScreenshotUIElementPolicy.Candidate] = []
        for index in 0..<(ScreenshotUIElementPolicy.maximumCandidates + 8) {
            candidates = ScreenshotUIElementPolicy.appendingCandidate(
                candidates,
                ScreenshotUIElementPolicy.Candidate(
                    rect: ScreenshotRect(x: Double(index), y: 0, width: 10, height: 10),
                    role: "AXGroup"
                )
            )
        }
        expectEqual(candidates.count, ScreenshotUIElementPolicy.maximumCandidates)
        expectEqual(
            ScreenshotUIElementPolicy.pickBestCandidate(candidates),
            ScreenshotRect(x: 0, y: 0, width: 10, height: 10)
        )

        var inPlaceCandidates: [ScreenshotUIElementPolicy.Candidate] = []
        var valueCandidates: [ScreenshotUIElementPolicy.Candidate] = []
        for index in 0..<(ScreenshotUIElementPolicy.maximumCandidates + 8) {
            let candidate = ScreenshotUIElementPolicy.Candidate(
                rect: ScreenshotRect(x: Double(index), y: 20, width: 10, height: 10),
                role: index == 0 ? "AXButton" : "AXGroup"
            )
            ScreenshotUIElementPolicy.appendCandidate(candidate, to: &inPlaceCandidates)
            valueCandidates = ScreenshotUIElementPolicy.appendingCandidate(valueCandidates, candidate)
        }
        expectEqual(inPlaceCandidates.count, ScreenshotUIElementPolicy.maximumCandidates)
        expectEqual(inPlaceCandidates, valueCandidates)
    }

    private static func screenshotUIElementDescentStaysInsideBudgets() {
        let window = ScreenshotRect(x: 0, y: 0, width: 800, height: 600)
        let web = ScreenshotRect(x: 0, y: 0, width: 400, height: 300)
        let card = ScreenshotRect(x: 20, y: 20, width: 200, height: 80)
        let link = ScreenshotRect(x: 30, y: 30, width: 80, height: 20)
        let word = ScreenshotRect(x: 32, y: 32, width: 40, height: 16)
        let outside = ScreenshotRect(x: 500, y: 20, width: 80, height: 20)

        let tree: [Int: [(id: Int, role: String, rect: ScreenshotRect)]] = [
            0: [
                (1, "AXGroup", card),
                (2, "AXButton", outside)
            ],
            1: [
                (3, "AXLink", link)
            ],
            3: [
                (4, "AXStaticText", word)
            ]
        ]

        let candidates = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXWebArea",
            rootRect: web,
            pointX: 36,
            pointY: 36,
            window: window,
            hasBudget: { true },
            childrenOf: { tree[$0] ?? [] }
        )

        expectEqual(
            ScreenshotUIElementPolicy.pickBestCandidate(candidates),
            link
        )
        expectFalse(candidates.contains(where: { $0.role == "AXButton" }))

        var visits = 0
        _ = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXWebArea",
            rootRect: web,
            pointX: 36,
            pointY: 36,
            window: window,
            hasBudget: {
                visits += 1
                return visits <= 2
            },
            childrenOf: { tree[$0] ?? [] }
        )
        expectTrue(visits <= 4)

        var huge: [Int: [(id: Int, role: String, rect: ScreenshotRect)]] = [:]
        huge[0] = (1...40).map { index in
            (
                index,
                "AXGroup",
                ScreenshotRect(x: 10, y: 10, width: 50, height: 50)
            )
        }
        let capped = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXWebArea",
            rootRect: web,
            pointX: 36,
            pointY: 36,
            window: window,
            hasBudget: { true },
            childrenOf: { huge[$0] ?? [] }
        )
        expectTrue(capped.count <= ScreenshotUIElementPolicy.maximumCandidates)
        expectTrue(capped.count <= ScreenshotUIElementPolicy.maximumChildrenPerNode + 1)
    }

    private static func screenshotUIElementDescentEmitsPostOrderAndDescendsRowsAndCells() {
        let window = ScreenshotRect(x: 0, y: 0, width: 1000, height: 800)
        let web = ScreenshotRect(x: 0, y: 0, width: 800, height: 600)
        let outerGroup = ScreenshotRect(x: 20, y: 20, width: 500, height: 400)
        let innerCard = ScreenshotRect(x: 40, y: 40, width: 300, height: 200)
        let badge = ScreenshotRect(x: 60, y: 60, width: 80, height: 30)

        let nestedGroups: [Int: [(id: Int, role: String, rect: ScreenshotRect)]] = [
            0: [(1, "AXGroup", outerGroup)],
            1: [(2, "AXGroup", innerCard)],
            2: [(3, "AXGroup", badge)]
        ]
        let groupCandidates = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXWebArea",
            rootRect: web,
            pointX: 80,
            pointY: 75,
            window: window,
            hasBudget: { true },
            childrenOf: { nestedGroups[$0] ?? [] }
        )
        // Post-order (deepest-first): badge must come before innerCard and outerGroup.
        expectEqual(groupCandidates.first?.rect, badge)
        expectEqual(ScreenshotUIElementPolicy.pickBestCandidate(groupCandidates), badge)

        // AXRow and AXCell are preferred roles that still descend to reach inner controls.
        expectTrue(ScreenshotUIElementPolicy.shouldDescend(role: "AXRow"))
        expectTrue(ScreenshotUIElementPolicy.shouldDescend(role: "AXCell"))
        expectTrue(ScreenshotUIElementPolicy.shouldDescend(role: "AXToolbar"))
        expectFalse(ScreenshotUIElementPolicy.shouldDescend(role: "AXButton"))
        expectFalse(ScreenshotUIElementPolicy.shouldDescend(role: "AXLink"))
        expectFalse(ScreenshotUIElementPolicy.shouldDescend(role: "AXStaticText"))

        let table = ScreenshotRect(x: 20, y: 20, width: 600, height: 400)
        let row = ScreenshotRect(x: 20, y: 40, width: 600, height: 44)
        let cell = ScreenshotRect(x: 400, y: 42, width: 180, height: 40)
        let rowButton = ScreenshotRect(x: 460, y: 48, width: 80, height: 28)
        let tableTree: [Int: [(id: Int, role: String, rect: ScreenshotRect)]] = [
            0: [(1, "AXRow", row)],
            1: [(2, "AXCell", cell)],
            2: [(3, "AXButton", rowButton)]
        ]
        let buttonHit = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXTable",
            rootRect: table,
            pointX: 490,
            pointY: 60,
            window: window,
            hasBudget: { true },
            childrenOf: { tableTree[$0] ?? [] }
        )
        expectEqual(ScreenshotUIElementPolicy.pickBestCandidate(buttonHit), rowButton)
        expectTrue(buttonHit.contains(where: { $0.role == "AXRow" && $0.rect == row }))
        expectTrue(buttonHit.contains(where: { $0.role == "AXCell" && $0.rect == cell }))

        // Point inside row but outside cell/button still picks the row.
        let rowHit = ScreenshotUIElementDescent.collect(
            rootID: 0,
            rootRole: "AXTable",
            rootRect: table,
            pointX: 100,
            pointY: 60,
            window: window,
            hasBudget: { true },
            childrenOf: { tableTree[$0] ?? [] }
        )
        expectEqual(ScreenshotUIElementPolicy.pickBestCandidate(rowHit), row)
    }

    private static func screenshotAXWakePolicyLeavesExistingAssistiveStateAlone() {
        expectFalse(ScreenshotAXWakePolicy.shouldSetAttribute(currentValue: true))
        expectTrue(ScreenshotAXWakePolicy.shouldSetAttribute(currentValue: false))
        expectTrue(ScreenshotAXWakePolicy.shouldSetAttribute(currentValue: nil))

        expectNil(ScreenshotAXWakePolicy.restoreValue(didSet: false, previous: false))
        expectNil(ScreenshotAXWakePolicy.restoreValue(didSet: false, previous: true))
        expectEqual(ScreenshotAXWakePolicy.restoreValue(didSet: true, previous: false), false)
        expectEqual(ScreenshotAXWakePolicy.restoreValue(didSet: true, previous: nil), false)
        expectEqual(ScreenshotAXWakePolicy.restoreValue(didSet: true, previous: true), true)
    }

    private static func screenshotAXHostProcessResolvesElectronHelperBundles() {
        expectEqual(
            ScreenshotAXHostProcess.hostBundlePath(
                fromHelperPath: "/Applications/Lark.app/Contents/Frameworks/Lark Framework.framework/Versions/A/Helpers/Lark Helper.app"
            ),
            "/Applications/Lark.app"
        )
        expectEqual(
            ScreenshotAXHostProcess.hostBundlePath(
                fromHelperPath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Renderer).app"
            ),
            "/Applications/Visual Studio Code.app"
        )
        expectEqual(
            ScreenshotAXHostProcess.hostBundlePath(
                fromHelperPath: "/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app/Contents/Frameworks/WeChatAppEx Framework.framework/Versions/C/Helpers/WeChatAppEx Helper (Renderer).app"
            ),
            "/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app"
        )
        expectNil(
            ScreenshotAXHostProcess.hostBundlePath(fromHelperPath: "/Applications/ChatGPT.app")
        )
        expectNil(
            ScreenshotAXHostProcess.hostBundlePath(
                fromHelperPath: "/Applications/Ghostty.app/Contents/MacOS/ghostty"
            )
        )
    }

    private static func screenshotAXHostProcessScopesWakeToLazyWebApps() {
        expectTrue(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.google.Chrome",
                frameworkEntries: [],
                isHelperResolved: false
            )
        )
        expectTrue(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.custom.electronapp",
                frameworkEntries: ["Electron Framework.framework"],
                isHelperResolved: false
            )
        )
        expectTrue(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.custom.cefapp",
                frameworkEntries: ["Chromium Embedded Framework.framework"],
                isHelperResolved: false
            )
        )
        expectTrue(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.unknown.app",
                frameworkEntries: [],
                isHelperResolved: true
            )
        )
        // Native AppKit/SwiftUI/WebKit apps must never be forced into AXEnhancedUserInterface.
        expectFalse(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.apple.Safari",
                frameworkEntries: [],
                isHelperResolved: false
            )
        )
        expectFalse(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.apple.dt.Xcode",
                frameworkEntries: ["DVTFoundation.framework"],
                isHelperResolved: false
            )
        )
        expectFalse(
            ScreenshotAXHostProcess.requiresAccessibilityWake(
                bundleIdentifier: "com.apple.finder",
                frameworkEntries: [],
                isHelperResolved: false
            )
        )
        // Fast bundle-ID check avoids filesystem lookup for known Chromium/Electron apps.
        expectTrue(ScreenshotAXHostProcess.matchesKnownLazyAXBundleIdentifier("com.google.Chrome"))
        expectTrue(ScreenshotAXHostProcess.matchesKnownLazyAXBundleIdentifier("com.microsoft.VSCode"))
        expectFalse(ScreenshotAXHostProcess.matchesKnownLazyAXBundleIdentifier("com.apple.Safari"))
        expectFalse(ScreenshotAXHostProcess.matchesKnownLazyAXBundleIdentifier("com.apple.finder"))
    }

    private static func screenshotSpatialIndexEnforcesZOrderLeafStabilityContainersAndCap() {
        let screen = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        let frontWindow = ScreenshotSpatialIndex.WindowEntry(
            windowID: 101,
            rect: ScreenshotRect(x: 100, y: 100, width: 500, height: 400),
            processID: 1001
        )
        let backWindow = ScreenshotSpatialIndex.WindowEntry(
            windowID: 202,
            rect: ScreenshotRect(x: 0, y: 0, width: 1200, height: 800),
            processID: 2002
        )

        var index = ScreenshotSpatialIndex(windows: [frontWindow, backWindow])

        let backButton = ScreenshotRect(x: 200, y: 200, width: 120, height: 40)
        index.insert(
            elements: [.init(rect: backButton, role: "AXButton", depth: 2)],
            forWindowID: backWindow.windowID
        )

        // Z-order occlusion: overlapping point resolves to frontWindow, never leaking backWindow's button.
        let occluded = index.query(atX: 250, y: 220)!
        expectEqual(occluded.window.windowID, frontWindow.windowID)
        expectTrue(occluded.candidates.isEmpty)
        expectNil(occluded.preferred)
        expectFalse(occluded.hitExploredLeaf)

        // Exposed portion of backWindow still returns backWindow.
        let exposed = index.query(atX: 900, y: 600)!
        expectEqual(exposed.window.windowID, backWindow.windowID)

        // Insert leaf button + enclosing container card into frontWindow.
        let card = ScreenshotRect(x: 120, y: 120, width: 400, height: 300)
        let frontButton = ScreenshotRect(x: 150, y: 150, width: 180, height: 40)
        index.insert(
            elements: [
                .init(rect: card, role: "AXGroup", depth: 1),
                .init(rect: frontButton, role: "AXButton", depth: 2)
            ],
            forWindowID: frontWindow.windowID
        )

        // Leaf stability: moving anywhere inside frontButton (>3 pt away) stays a zero-IPC explored leaf hit.
        let hitLeft = index.query(atX: 160, y: 170)!
        let hitRight = index.query(atX: 310, y: 170)!
        expectTrue(hitLeft.hitExploredLeaf)
        expectTrue(hitRight.hitExploredLeaf)
        expectEqual(hitLeft.preferred, frontButton)
        expectEqual(hitRight.preferred, frontButton)

        // Container retention for instant scroll-wheel hierarchy stepping.
        let hierarchy = ScreenshotSnapHierarchy.build(
            candidates: hitRight.candidates,
            preferredRect: hitRight.preferred,
            windowRect: hitRight.window.rect,
            screenBounds: screen
        )
        expectEqual(hierarchy.levels.map(\.kind), [.element, .element, .window, .fullScreen])
        expectEqual(hierarchy.levels[0].rect, frontButton)
        expectEqual(hierarchy.levels[1].rect, card)
        expectEqual(hierarchy.current?.rect, frontButton)

        // Moving off the leaf button into unexplored space inside the container card is NOT an explored leaf.
        let unexploredInCard = index.query(atX: 450, y: 350)!
        expectFalse(unexploredInCard.hitExploredLeaf)
        expectEqual(unexploredInCard.preferred, card)

        // Recording an exploredPoint uses a tight radius (<= 3 pt) so adjacent small
        // controls (e.g. 12 pt traffic lights / checkboxes) are never swallowed.
        expectTrue(ScreenshotSpatialIndex.exploredPointRadius <= 3.0)
        index.insert(elements: [], forWindowID: frontWindow.windowID, exploredPoint: (450, 350))
        expectTrue(index.query(atX: 452, y: 352)!.hitExploredLeaf)
        expectFalse(index.query(atX: 455, y: 350)!.hitExploredLeaf)
        expectFalse(index.query(atX: 490, y: 390)!.hitExploredLeaf)

        // Catch-all container roles (AXSheet/AXPopover/AXDrawer/AXLayoutArea/AXUnknown),
        // wrapper-prone AXLink/AXImage, and strict ancestors (`isLeaf: false`) must NOT
        // default to `isLeaf = true` or suppress future AX probing.
        var nonLeafIndex = ScreenshotSpatialIndex(windows: [backWindow])
        let wrapperRoles = [
            "AXSheet", "AXPopover", "AXDrawer", "AXLayoutArea",
            "AXUnknown", "AXLink", "AXImage"
        ]
        for (idx, role) in wrapperRoles.enumerated() {
            let x = 20.0 + Double(idx * 100)
            nonLeafIndex.insert(
                elements: [.init(rect: ScreenshotRect(x: x, y: 20, width: 80, height: 60), role: role, depth: 1)],
                forWindowID: backWindow.windowID
            )
            let q = nonLeafIndex.query(atX: x + 20, y: 40)!
            expectFalse(q.hitExploredLeaf)
            expectEqual(q.candidates.first?.role, role)
        }
        // Strict ancestor passed explicitly with `isLeaf: false` never blocks probing
        // even when its role is an atomic leaf role.
        nonLeafIndex.insert(
            elements: [
                .init(
                    rect: ScreenshotRect(x: 800, y: 20, width: 120, height: 60),
                    role: "AXButton",
                    depth: 1,
                    isLeaf: false
                )
            ],
            forWindowID: backWindow.windowID
        )
        expectFalse(nonLeafIndex.query(atX: 840, y: 40)!.hitExploredLeaf)

        // Strict weak ordering: 30 distinct overlapping rects with near-equal fractional
        // areas (400.0, 400.4, 400.8, ... with conflicting depths) must sort deterministically
        // without violating strict weak ordering.
        var swoIndex = ScreenshotSpatialIndex(windows: [backWindow])
        var nearEqual: [ScreenshotSpatialIndex.ElementEntry] = []
        for i in 0..<30 {
            let width = 40.0 + Double(i) * 0.04 // areas 400.0, 400.4, 400.8, ...
            nearEqual.append(
                .init(
                    rect: ScreenshotRect(x: 270.0 + Double(i), y: 290.0, width: width, height: 10.0),
                    role: "AXGroup",
                    depth: 30 - i
                )
            )
        }
        swoIndex.insert(elements: nearEqual, forWindowID: backWindow.windowID)
        expectEqual(swoIndex.elementCount(forWindowID: backWindow.windowID), 30)
        let swoResult = swoIndex.query(atX: 305, y: 295)!
        expectEqual(swoResult.candidates.count, 30)
        for i in 1..<swoResult.candidates.count {
            let prevArea = Int(swoResult.candidates[i - 1].rect.area.rounded())
            let currArea = Int(swoResult.candidates[i].rect.area.rounded())
            expectTrue(prevArea <= currArea)
        }

        // Deduplication merges identical rects & per-window cap prevents unbounded growth
        // and skips recording `exploredPoint` when incoming elements were dropped by cap.
        var capIndex = ScreenshotSpatialIndex(windows: [backWindow])
        let dupRect = ScreenshotRect(x: 50, y: 50, width: 60, height: 24)
        capIndex.insert(
            elements: [
                .init(rect: dupRect, role: "AXGroup", depth: 1),
                .init(rect: dupRect, role: "AXButton", depth: 2)
            ],
            forWindowID: backWindow.windowID
        )
        expectEqual(capIndex.elementCount(forWindowID: backWindow.windowID), 1)
        let mergedHit = capIndex.query(atX: 60, y: 60)!
        expectTrue(mergedHit.hitExploredLeaf)
        expectEqual(mergedHit.candidates.first?.role, "AXButton")

        var bulk: [ScreenshotSpatialIndex.ElementEntry] = []
        bulk.reserveCapacity(ScreenshotSpatialIndex.maximumElementsPerWindow + 200)
        for i in 0..<(ScreenshotSpatialIndex.maximumElementsPerWindow + 200) {
            let col = i % 100
            let row = i / 100
            bulk.append(
                .init(
                    rect: ScreenshotRect(x: Double(col * 10), y: Double(row * 10), width: 8, height: 8),
                    role: "AXButton",
                    depth: 1
                )
            )
        }
        capIndex.insert(elements: bulk, forWindowID: backWindow.windowID, exploredPoint: (1150, 750))
        expectEqual(capIndex.elementCount(forWindowID: backWindow.windowID), ScreenshotSpatialIndex.maximumElementsPerWindow)
        // Because cap dropped elements, `exploredPoint` at (1150, 750) must NOT be marked explored.
        expectFalse(capIndex.query(atX: 1150, y: 750)!.hitExploredLeaf)

        // Equal-area tie-breaking: leaf role wins over container role at identical area; smaller perimeter wins same rank.
        var orderIndex = ScreenshotSpatialIndex(windows: [backWindow])
        let containerRect = ScreenshotRect(x: 100, y: 100, width: 100, height: 100)
        let leafRect = ScreenshotRect(x: 100, y: 100, width: 50, height: 200)
        orderIndex.insert(
            elements: [
                .init(rect: containerRect, role: "AXGroup", depth: 1),
                .init(rect: leafRect, role: "AXButton", depth: 1)
            ],
            forWindowID: backWindow.windowID
        )
        let orderHit = orderIndex.query(atX: 120, y: 120)!
        expectEqual(orderHit.candidates.map(\.role), ["AXButton", "AXGroup"])
        expectEqual(orderHit.preferred, leafRect)
    }

    private static func screenshotExportLayoutAddsShadowPadding() {
        // Canvas margin follows contentPadding only (slider「间距」), with or without shadow.
        let withPad = ScreenshotExportLayout.canvasSize(
            imageWidth: 200,
            imageHeight: 100,
            style: ScreenshotStyle(cornerRadius: 0, shadowEnabled: false, shadowBlur: 18, contentPadding: 24),
            selectionWidthPoints: 200
        )
        expectEqual(withPad.contentPadding, 24)
        expectEqual(withPad.shadowBleed, 0)
        expectEqual(withPad.padding, 24)
        expectEqual(withPad.width, 248)
        expectEqual(withPad.height, 148)

        let withShadow = ScreenshotExportLayout.canvasSize(
            imageWidth: 200,
            imageHeight: 100,
            style: ScreenshotStyle(cornerRadius: 0, shadowEnabled: true, shadowBlur: 18, contentPadding: 24),
            selectionWidthPoints: 200
        )
        // Shadow may still report recommended bleed, but canvas size must match contentPadding.
        expectEqual(withShadow.contentPadding, 24)
        expectTrue(withShadow.shadowBleed > 0)
        expectEqual(withShadow.padding, 24)
        expectEqual(withShadow.width, withPad.width)

        let zeroPad = ScreenshotExportLayout.canvasSize(
            imageWidth: 200,
            imageHeight: 100,
            style: ScreenshotStyle(cornerRadius: 0, shadowEnabled: true, shadowBlur: 18, contentPadding: 0),
            selectionWidthPoints: 200
        )
        expectEqual(zeroPad.contentPadding, 0)
        expectEqual(zeroPad.padding, 0)
        expectEqual(zeroPad.width, 200)
        expectEqual(zeroPad.height, 100)

        // Reducing padding must shrink the export canvas (regression for「调小间距无效」).
        let pad12 = ScreenshotExportLayout.canvasSize(
            imageWidth: 400,
            imageHeight: 200,
            style: ScreenshotStyle(contentPadding: 12),
            selectionWidthPoints: 200
        )
        let pad48 = ScreenshotExportLayout.canvasSize(
            imageWidth: 400,
            imageHeight: 200,
            style: ScreenshotStyle(contentPadding: 48),
            selectionWidthPoints: 200
        )
        expectEqual(pad12.contentPadding, 24) // 12pt × 2x
        expectEqual(pad48.contentPadding, 96) // 48pt × 2x
        expectTrue(pad48.width > pad12.width)
        expectTrue(pad48.height > pad12.height)

        // 2x density: 20pt corner → 40px; 50pt → 100px (clamped to half short side).
        let r20 = ScreenshotExportLayout.scaledCornerRadius(
            style: ScreenshotStyle(cornerRadius: 20),
            imageWidth: 400,
            imageHeight: 300,
            selectionWidthPoints: 200
        )
        expectEqual(r20, 40)

        let r50 = ScreenshotExportLayout.scaledCornerRadius(
            style: ScreenshotStyle(cornerRadius: 50),
            imageWidth: 400,
            imageHeight: 300,
            selectionWidthPoints: 200
        )
        expectEqual(r50, 100)

        let clamped = ScreenshotExportLayout.scaledCornerRadius(
            style: ScreenshotStyle(cornerRadius: 200),
            imageWidth: 40,
            imageHeight: 100,
            selectionWidthPoints: 20
        )
        expectEqual(clamped, 20)

        expectEqual(AppSettings().screenshotStyle.contentPadding, 24)
    }

    private static func screenshotExportPixelLayoutAlignsFractionalPaddingSymmetrically() {
        let zero = ScreenshotExportLayout.pixelAlignedCanvas(
            imageWidth: 283,
            imageHeight: 190,
            style: ScreenshotStyle(cornerRadius: 16, shadowEnabled: false, contentPadding: 0),
            selectionWidthPoints: 141.5
        )
        expectEqual(zero.padding, 0)
        expectEqual(zero.width, 283)
        expectEqual(zero.height, 190)
        expectEqual(zero.contentOriginX, 0)
        expectEqual(zero.contentOriginY, 0)

        let integerRetina = ScreenshotExportLayout.pixelAlignedCanvas(
            imageWidth: 400,
            imageHeight: 200,
            style: ScreenshotStyle(cornerRadius: 16, shadowEnabled: true, contentPadding: 12),
            selectionWidthPoints: 200
        )
        expectEqual(integerRetina.padding, 24)
        expectEqual(integerRetina.width, 448)
        expectEqual(integerRetina.height, 248)
        expectEqual(integerRetina.contentOriginX, 24)
        expectEqual(integerRetina.contentOriginY, 24)

        // 10pt × 283 / 141.7 ≈ 19.97px，向上取整到 20。
        let roundsUp = ScreenshotExportLayout.pixelAlignedCanvas(
            imageWidth: 283,
            imageHeight: 190,
            style: ScreenshotStyle(cornerRadius: 18, shadowEnabled: true, contentPadding: 10),
            selectionWidthPoints: 141.7
        )
        expectEqual(roundsUp.padding, 20)
        expectEqual(roundsUp.width, 323)
        expectEqual(roundsUp.height, 230)
        expectEqual(roundsUp.contentOriginX, 20)
        expectEqual(roundsUp.contentOriginY, 20)

        // 10pt × 283 / 138.7 ≈ 20.40px，向下取整到 20。
        let roundsDown = ScreenshotExportLayout.pixelAlignedCanvas(
            imageWidth: 283,
            imageHeight: 190,
            style: ScreenshotStyle(cornerRadius: 18, shadowEnabled: true, contentPadding: 10),
            selectionWidthPoints: 138.7
        )
        expectEqual(roundsDown.padding, 20)
        expectEqual(roundsDown.width, 323)
        expectEqual(roundsDown.height, 230)
        expectEqual(roundsDown.contentOriginX, 20)
        expectEqual(roundsDown.contentOriginY, 20)
    }

    private static func screenshotShadowFollowsContentPadding() {
        // 阴影没有单独的滑块，大小跟随「间距」；旧设置里存的 shadowBlur 不再起作用。
        let blur24 = ScreenshotExportLayout.shadowBlurPoints(
            style: ScreenshotStyle(shadowEnabled: true, shadowBlur: 60, contentPadding: 24)
        )
        expectTrue(abs(blur24 - 16.8) < 0.0001)
        expectEqual(
            ScreenshotExportLayout.shadowBlurPoints(style: ScreenshotStyle(shadowEnabled: true, contentPadding: 0)),
            0
        )
        expectEqual(
            ScreenshotExportLayout.shadowBlurPoints(style: ScreenshotStyle(shadowEnabled: true, contentPadding: 120)),
            ScreenshotExportLayout.maxShadowBlurPoints
        )
        expectTrue(abs(
            ScreenshotExportLayout.scaledShadowBlur(
                style: ScreenshotStyle(shadowEnabled: true, contentPadding: 24),
                pointsToPixels: 2
            ) - 33.6
        ) < 0.0001)

        // 阴影向下延伸（模糊 + 偏移）始终落在间距内，不会在画布底边被切出硬边。
        for padding in stride(from: 0.0, through: 120.0, by: 1.0) {
            let blur = ScreenshotExportLayout.shadowBlurPoints(
                style: ScreenshotStyle(shadowEnabled: true, contentPadding: padding)
            )
            expectTrue(blur * (1 + ScreenshotExportLayout.shadowOffsetPerBlur) <= padding + 0.0001)
        }
    }

    private static func screenshotToolSizesAreRememberedPerDisplay() {
        let external = ScreenshotDisplayProfile.key(pointWidth: 1920, pointHeight: 1080, scale: 1)
        let retina = ScreenshotDisplayProfile.key(pointWidth: 1512, pointHeight: 982, scale: 2)
        expectEqual(external, "1920x1080@1x")
        expectEqual(retina, "1512x982@2x")
        expectEqual(ScreenshotDisplayProfile.key(pointWidth: 1440, pointHeight: 900, scale: 1.5), "1440x900@1.50x")

        var style = ScreenshotStyle()
        style.rememberToolSizes(
            ScreenshotToolSizes(strokeWidthNormalized: 0.03, textFontNormalized: 0.06),
            forDisplay: external
        )
        style.rememberToolSizes(
            ScreenshotToolSizes(strokeWidthNormalized: 0.008, textFontNormalized: 0.025),
            forDisplay: retina
        )
        expectEqual(style.toolSizes(forDisplay: external).strokeWidthNormalized, 0.03)
        expectEqual(style.toolSizes(forDisplay: external).textFontNormalized, 0.06)
        expectEqual(style.toolSizes(forDisplay: retina).strokeWidthNormalized, 0.008)
        // 未记录的屏幕沿用最近一次使用的值。
        expectEqual(style.toolSizes(forDisplay: "2560x1440@2x").strokeWidthNormalized, 0.008)
        expectEqual(style.toolSizes(forDisplay: nil).textFontNormalized, 0.025)

        do {
            let data = try JSONEncoder().encode(style)
            let decoded = try JSONDecoder().decode(ScreenshotStyle.self, from: data)
            expectEqual(decoded, style)
            let legacy = try JSONDecoder().decode(
                ScreenshotStyle.self,
                from: Data(#"{"strokeWidthNormalized":0.02}"#.utf8)
            )
            expectEqual(legacy.toolSizesByDisplay, [:])
            expectEqual(legacy.toolSizes(forDisplay: retina).strokeWidthNormalized, 0.02)
        } catch {
            expectTrue(false, "Per-display tool sizes should round-trip")
        }
    }

    private static func screenshotAnnotationColorSupportsCustomColorsAndRemembersChoice() {
        // 色板去掉黑白，只留 6 个预设色。
        expectEqual(ScreenshotAnnotationColor.presets.count, 6)
        expectFalse(ScreenshotAnnotationColor.presets.contains(.white))
        expectFalse(ScreenshotAnnotationColor.presets.contains(.black))
        do {
            // 旧数据里的颜色名照常读取，预设色仍按名字写出，旧版本也能读。
            let legacy = try JSONDecoder().decode(
                ScreenshotAnnotation.self,
                from: Data(#"{"kind":"arrow","startX":0,"startY":0,"endX":1,"endY":1,"color":"black"}"#.utf8)
            )
            expectEqual(legacy.color, .black)
            expectEqual(String(decoding: try JSONEncoder().encode(ScreenshotAnnotationColor.blue), as: UTF8.self), #""blue""#)
            // 色盘里的颜色写成 #RRGGBB。
            let custom = ScreenshotAnnotationColor(red: 0.2, green: 0.6, blue: 0.4)
            expectEqual(custom.hexString, "#339966")
            expectFalse(custom.isPreset)
            let roundTrip = try JSONDecoder().decode(ScreenshotAnnotationColor.self, from: JSONEncoder().encode(custom))
            expectEqual(roundTrip, custom)
            // 无法识别的值退回默认红色。
            expectEqual(try JSONDecoder().decode(ScreenshotAnnotationColor.self, from: Data(#""teal""#.utf8)), .default)
            // 记住上次的颜色和色盘颜色；旧设置没有这两项时用默认值。
            let style = ScreenshotStyle(annotationColor: custom, customAnnotationColor: custom)
            let decoded = try JSONDecoder().decode(ScreenshotStyle.self, from: JSONEncoder().encode(style))
            expectEqual(decoded.annotationColor, custom)
            expectEqual(decoded.customAnnotationColor, custom)
            let old = try JSONDecoder().decode(ScreenshotStyle.self, from: Data("{}".utf8))
            expectEqual(old.annotationColor, .default)
            expectNil(old.customAnnotationColor)
        } catch {
            expectTrue(false, "Annotation color coding failed: \(error)")
        }
    }

    private static func screenshotRecolorTargetsSelectedThenLatestAnnotation() {
        let arrow = ScreenshotAnnotation(kind: .arrow, startX: 0, startY: 0, endX: 1, endY: 1, color: .red)
        let rectangle = ScreenshotAnnotation(kind: .rectangle, startX: 0, startY: 0, endX: 0.5, endY: 0.5, color: .red)
        let mosaic = ScreenshotAnnotation(kind: .mosaic, startX: 0, startY: 0, endX: 0.2, endY: 0.2)
        let annotations = [arrow, rectangle]
        // 没有点选：改最新添加的那条。
        expectEqual(ScreenshotAnnotationRecolor.targetIndex(in: annotations, selectedID: nil, color: .blue), 1)
        // 点选了某条：改点选的那条（与删除相同）。
        expectEqual(ScreenshotAnnotationRecolor.targetIndex(in: annotations, selectedID: arrow.id, color: .blue), 0)
        // 颜色相同、马赛克、没有标注、点选的已不存在：不改。
        expectNil(ScreenshotAnnotationRecolor.targetIndex(in: annotations, selectedID: arrow.id, color: .red))
        expectNil(ScreenshotAnnotationRecolor.targetIndex(in: annotations + [mosaic], selectedID: nil, color: .blue))
        expectNil(ScreenshotAnnotationRecolor.targetIndex(in: [], selectedID: nil, color: .blue))
        expectNil(ScreenshotAnnotationRecolor.targetIndex(in: annotations, selectedID: UUID(), color: .blue))
    }

    private static func screenshotCurvedArrowBulgesConsistentlyAndHitTestsArc() {
        // 横向箭头（左上坐标）无论方向都向上拱起。
        let rightward = ScreenshotCurvedArrowGeometry.curvature(startX: 0, startY: 50, endX: 100, endY: 50)
        let rightControl = ScreenshotCurvedArrowGeometry.controlPoint(
            startX: 0, startY: 50, endX: 100, endY: 50, curvature: rightward
        )
        expectTrue(rightControl.y < 50, "Rightward arrow should bulge upward")
        let leftward = ScreenshotCurvedArrowGeometry.curvature(startX: 100, startY: 50, endX: 0, endY: 50)
        let leftControl = ScreenshotCurvedArrowGeometry.controlPoint(
            startX: 100, startY: 50, endX: 0, endY: 50, curvature: leftward
        )
        expectTrue(leftControl.y < 50, "Leftward arrow should bulge upward")

        // y 轴向上的导出坐标翻转后仍在同一视觉侧（y 更大即更靠上）。
        let exportControl = ScreenshotCurvedArrowGeometry.controlPoint(
            startX: 0, startY: 50, endX: 100, endY: 50, curvature: rightward, yAxisUp: true
        )
        expectTrue(exportControl.y > 50, "Export control point should stay above the chord")

        let curved = ScreenshotAnnotation(
            kind: .arrow,
            startX: 0.1,
            startY: 0.5,
            endX: 0.9,
            endY: 0.5,
            lineWidthNormalized: 0.01,
            curvature: rightward
        )
        expectEqual(curved.curvature, rightward)
        // 弧顶约在弦中点上方 curvature / 2 × 弦长处。
        let apexY = 0.5 - rightward * 0.8 / 2
        expectTrue(ScreenshotAnnotationHitTest.hits(curved, x: 0.5, y: apexY, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(curved, x: 0.5, y: 0.5, threshold: 0.02))
        expectEqual(
            ScreenshotAnnotation(kind: .line, startX: 0, startY: 0, endX: 1, endY: 1, curvature: 0.3).curvature,
            0
        )
        do {
            let decoded = try JSONDecoder().decode(
                ScreenshotAnnotation.self,
                from: JSONEncoder().encode(curved)
            )
            expectEqual(decoded, curved)
            let legacy = try JSONDecoder().decode(
                ScreenshotAnnotation.self,
                from: Data(#"{"kind":"arrow","startX":0,"startY":0,"endX":1,"endY":1}"#.utf8)
            )
            expectEqual(legacy.curvature, 0)
            expectEqual(legacy.lineStyle, .solid)
        } catch {
            expectTrue(false, "Curved arrow annotation should round-trip")
        }
    }

    private static func screenshotLineStylesPersistAndShiftSnapsToAxis() {
        let horizontal = ScreenshotLineGeometry.axisAligned(from: (10, 10), to: (80, 25))
        expectEqual(horizontal.x, 80)
        expectEqual(horizontal.y, 10)
        let vertical = ScreenshotLineGeometry.axisAligned(from: (10, 10), to: (14, -60))
        expectEqual(vertical.x, 10)
        expectEqual(vertical.y, -60)

        let wave = ScreenshotLineGeometry.wavePoints(startX: 0, startY: 0, endX: 120, endY: 0, lineWidth: 2)
        expectTrue(wave.count > 16)
        expectEqual(wave.first?.x, 0)
        expectTrue(abs(wave.last!.x - 120) < 0.0001 && abs(wave.last!.y) < 0.0001, "Wave should end on the line")
        expectTrue(wave.contains { $0.y < -1 } && wave.contains { $0.y > 1 }, "Wave should oscillate")
        // 拖长直线时，前段波形不随长度伸缩。
        let longer = ScreenshotLineGeometry.wavePoints(startX: 0, startY: 0, endX: 200, endY: 0, lineWidth: 2)
        let stableCount = wave.count - 30
        expectTrue(
            zip(wave.prefix(stableCount), longer.prefix(stableCount)).allSatisfy {
                abs($0.x - $1.x) < 1e-9 && abs($0.y - $1.y) < 1e-9
            },
            "拖动直线终点时已画出的波形不应变化"
        )

        let dashed = ScreenshotAnnotation(kind: .line, startX: 0, startY: 0, endX: 1, endY: 0, lineStyle: .dashed)
        expectEqual(dashed.lineStyle, .dashed)
        expectEqual(
            ScreenshotAnnotation(kind: .rectangle, startX: 0, startY: 0, endX: 1, endY: 1, lineStyle: .wavy).lineStyle,
            .solid
        )

        do {
            let style = ScreenshotStyle(arrowCurved: true, lineStyle: .wavy)
            let decoded = try JSONDecoder().decode(ScreenshotStyle.self, from: JSONEncoder().encode(style))
            expectTrue(decoded.arrowCurved)
            expectEqual(decoded.lineStyle, .wavy)
            let legacy = try JSONDecoder().decode(ScreenshotStyle.self, from: Data("{}".utf8))
            expectFalse(legacy.arrowCurved)
            expectEqual(legacy.lineStyle, .solid)
        } catch {
            expectTrue(false, "Line style and arrow curve prefs should round-trip")
        }
    }

    private static func screenshotRectangleCornerRadiusPersistsAndScales() {
        // 圆角按屏幕点记住：400 点短边的选区里 12 点圆角归一化为 0.03。
        let normalized = ScreenshotStyle.annotationCornerRadius(radius: 12, selectionShortSide: 400)
        let rect = ScreenshotAnnotation(
            kind: .rectangle,
            startX: 0.1,
            startY: 0.1,
            endX: 0.6,
            endY: 0.6,
            cornerRadiusNormalized: normalized
        )
        expectTrue(abs(rect.rectangleCornerRadius(selectionShortSide: 400, rectWidth: 200, rectHeight: 200) - 12) < 1e-9)
        // 圆角不超过矩形短边的一半。
        expectEqual(rect.rectangleCornerRadius(selectionShortSide: 400, rectWidth: 200, rectHeight: 10), 5)
        expectEqual(
            ScreenshotAnnotation(kind: .arrow, startX: 0, startY: 0, endX: 1, endY: 1, cornerRadiusNormalized: 0.1)
                .cornerRadiusNormalized,
            0
        )

        // 缩放选区后圆角保持原来的屏幕尺寸。
        let rebased = ScreenshotAnnotationTransform.rebase(
            [rect],
            from: ScreenshotRect(x: 0, y: 0, width: 400, height: 400),
            to: ScreenshotRect(x: 0, y: 0, width: 800, height: 800)
        )[0]
        expectTrue(abs(rebased.rectangleCornerRadius(selectionShortSide: 800, rectWidth: 200, rectHeight: 200) - 12) < 1e-9)

        do {
            let decodedRect = try JSONDecoder().decode(ScreenshotAnnotation.self, from: JSONEncoder().encode(rect))
            expectEqual(decodedRect, rect)
            let style = ScreenshotStyle(rectangleCornerRadius: 16)
            let decoded = try JSONDecoder().decode(ScreenshotStyle.self, from: JSONEncoder().encode(style))
            expectEqual(decoded.rectangleCornerRadius, 16)
            let legacy = try JSONDecoder().decode(ScreenshotStyle.self, from: Data("{}".utf8))
            expectEqual(legacy.rectangleCornerRadius, 0)
            expectEqual(ScreenshotStyle(rectangleCornerRadius: 999).rectangleCornerRadius, 40)
        } catch {
            expectTrue(false, "Rectangle corner radius should round-trip")
        }
    }

    private static func screenshotPenStrokesPersistMoveAndHitTest() {
        let points = [
            ScreenshotPoint(x: 0.1, y: 0.2),
            ScreenshotPoint(x: 0.3, y: 0.5),
            ScreenshotPoint(x: 0.6, y: 0.4)
        ]
        let pen = ScreenshotAnnotation(
            kind: .pen,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineStyle: .wavy,
            points: points
        )
        expectEqual(pen.points, points)
        expectEqual(pen.lineStyle, .wavy, "画笔保留线型")
        expectEqual(pen.startX, 0.1, "外接框取自笔迹")
        expectEqual(pen.endY, 0.5)
        expectEqual(
            ScreenshotAnnotation(kind: .rectangle, startX: 0, startY: 0, endX: 1, endY: 1, points: points).points,
            [],
            "非画笔标注不保存点"
        )

        do {
            let decoded = try JSONDecoder().decode(ScreenshotAnnotation.self, from: JSONEncoder().encode(pen))
            expectEqual(decoded, pen)
            let legacy = try JSONDecoder().decode(
                ScreenshotAnnotation.self,
                from: Data(#"{"kind":"line","startX":0,"startY":0,"endX":1,"endY":1}"#.utf8)
            )
            expectEqual(legacy.points, [])

            let style = ScreenshotStyle(lastAnnotationTool: .pen)
            let decodedStyle = try JSONDecoder().decode(ScreenshotStyle.self, from: JSONEncoder().encode(style))
            expectEqual(decodedStyle.lastAnnotationTool, .pen, "记住上次选择的画笔")
            let legacyStyle = try JSONDecoder().decode(ScreenshotStyle.self, from: Data("{}".utf8))
            expectEqual(legacyStyle.lastAnnotationTool, .rectangle, "旧设置默认矩形")
            let unknown = try JSONDecoder().decode(
                ScreenshotStyle.self,
                from: Data(#"{"lastAnnotationTool":"laser"}"#.utf8)
            )
            expectEqual(unknown.lastAnnotationTool, .rectangle, "不认识的工具回退到矩形")

            // 老用户的设置里没有这两项：默认记住上次的工具，行为不变。
            let legacyRemember = try JSONDecoder().decode(
                ScreenshotStyle.self,
                from: Data(#"{"lastAnnotationTool":"arrow"}"#.utf8)
            )
            expectTrue(legacyRemember.rememberLastAnnotationTool, "旧设置默认记住上次的工具")
            expectEqual(legacyRemember.defaultAnnotationTool, .rectangle, "默认工具缺省为矩形")
            expectEqual(legacyRemember.startingAnnotationTool, .arrow, "记住时沿用上次的工具")

            var fixed = ScreenshotStyle(lastAnnotationTool: .arrow)
            fixed.rememberLastAnnotationTool = false
            expectEqual(fixed.startingAnnotationTool, .rectangle, "不记住时默认选矩形")
            fixed.defaultAnnotationTool = .mosaic
            expectEqual(fixed.startingAnnotationTool, .mosaic, "不记住时用设置里的默认工具")
            let decodedFixed = try JSONDecoder().decode(ScreenshotStyle.self, from: JSONEncoder().encode(fixed))
            expectEqual(decodedFixed.rememberLastAnnotationTool, false)
            expectEqual(decodedFixed.defaultAnnotationTool, .mosaic)
            expectEqual(decodedFixed.lastAnnotationTool, .arrow, "关闭记住后仍保留上次的工具，重新开启时可沿用")
        } catch {
            expectTrue(false, "Pen annotation and last tool should round-trip")
        }

        let moved = pen.moved(dx: 0.1, dy: 0.1)
        expectTrue(abs(moved.points[0].x - 0.2) < 1e-9 && abs(moved.points[0].y - 0.3) < 1e-9, "移动时笔迹一起平移")
        expectTrue(abs(moved.startX - 0.2) < 1e-9 && abs(moved.endY - 0.6) < 1e-9)
        // 右缘 0.6 只能再右移 0.4。
        let clamped = pen.moved(dx: 0.9, dy: 0)
        expectTrue(abs(clamped.points[2].x - 1) < 1e-9, "移动不越出选区")

        let rebased = ScreenshotAnnotationTransform.rebase(
            [pen],
            from: ScreenshotRect(x: 0, y: 0, width: 100, height: 100),
            to: ScreenshotRect(x: 0, y: 0, width: 200, height: 100)
        )[0]
        expectTrue(abs(rebased.points[1].x - 0.15) < 1e-9 && abs(rebased.points[1].y - 0.5) < 1e-9, "裁剪变化后笔迹保持屏幕位置")

        expectTrue(ScreenshotAnnotationHitTest.hits(pen, x: 0.2, y: 0.35, threshold: 0.02), "点中笔迹线段")
        expectFalse(ScreenshotAnnotationHitTest.hits(pen, x: 0.1, y: 0.5, threshold: 0.02), "远离笔迹不命中")
    }

    private static func screenshotStrokeWidthIsFixedScreenPoints() {
        // 最细一档约 1 个屏幕点，不论选区多大。
        let thinnest = ScreenshotStyle.strokeWidthRange.lowerBound
        for side in [300.0, 1000.0, 2000.0] {
            let normalized = ScreenshotStyle.annotationLineWidth(strokeWidth: thinnest, selectionShortSide: side)
            let annotation = ScreenshotAnnotation(
                kind: .line,
                startX: 0,
                startY: 0,
                endX: 1,
                endY: 1,
                lineWidthNormalized: normalized
            )
            expectTrue(
                abs(annotation.lineWidthNormalized * side - 1) < 1e-9,
                "选区短边 \(side) 时最细的线应为 1 点"
            )
        }
        let thickest = ScreenshotStyle.strokeWidthRange.upperBound * ScreenshotStyle.strokeReferenceSide
        expectTrue(abs(thickest - 20) < 1e-9, "最粗约 20 点")
    }

    private static func screenshotPenGeometrySmoothsAndWaves() {
        // 带锯齿的水平笔迹：平滑后端点不动，抖动幅度变小。
        let jagged = (0...60).map { ScreenshotPoint(x: Double($0) * 2, y: $0 % 2 == 0 ? 1 : -1) }
        let stroke = ScreenshotPenGeometry.strokePoints(jagged, lineWidth: 2)
        expectEqual(stroke.first, jagged.first)
        expectEqual(stroke.last, jagged.last)
        let interior = stroke.dropFirst(5).dropLast(5)
        expectTrue(interior.allSatisfy { abs($0.y) < 0.5 }, "平滑后锯齿明显减小")

        let straight = [ScreenshotPoint(x: 0, y: 0), ScreenshotPoint(x: 60, y: 0), ScreenshotPoint(x: 120, y: 0)]
        let wave = ScreenshotPenGeometry.wavePoints(straight, lineWidth: 2)
        expectTrue(wave.count > 16)
        expectTrue(abs(wave.first!.y) < 1e-6 && abs(wave.last!.x - 120) < 1e-6 && abs(wave.last!.y) < 1e-6, "波浪两端落在笔迹上")
        expectTrue(wave.contains { $0.y < -1 } && wave.contains { $0.y > 1 }, "波浪沿笔迹起伏")
        expectTrue(wave.allSatisfy { abs($0.y) <= 2.4 + 1e-6 }, "振幅与直线波浪线一致")

        // 沿竖直方向画时，波形沿法线（横向）起伏。
        let vertical = ScreenshotPenGeometry.wavePoints(
            [ScreenshotPoint(x: 0, y: 0), ScreenshotPoint(x: 0, y: 120)],
            lineWidth: 2
        )
        expectTrue(vertical.contains { $0.x > 1 } && vertical.contains { $0.x < -1 })

        // 笔迹变长时，已画出部分的波形保持不动（绘制中不抖）。
        let curve = (0...80).map { ScreenshotPoint(x: Double($0) * 3, y: sin(Double($0) / 10) * 30) }
        let shortWave = ScreenshotPenGeometry.wavePoints(Array(curve.prefix(50)), lineWidth: 2)
        let longWave = ScreenshotPenGeometry.wavePoints(curve, lineWidth: 2)
        // 尾部半个波长的收尾区与平滑窗口之外，前段应完全一致。
        let stable = shortWave.count - 40
        expectTrue(stable > 20)
        expectTrue(
            zip(shortWave.prefix(stable), longWave.prefix(stable)).allSatisfy {
                abs($0.x - $1.x) < 1e-9 && abs($0.y - $1.y) < 1e-9
            },
            "笔迹变长时前段波形不应变化"
        )

        // 极长笔迹的采样点有上限。
        let long = [ScreenshotPoint(x: 0, y: 0), ScreenshotPoint(x: 1_000_000, y: 0)]
        expectTrue(ScreenshotPenGeometry.strokePoints(long, lineWidth: 2).count <= 6002, "采样点数有上限")
        expectEqual(ScreenshotPenGeometry.length(of: straight), 120)
    }

    private static func screenshotArrowGeometryProducesHead() {
        let layout = ScreenshotArrowGeometry.layout(
            startX: 0,
            startY: 0,
            endX: 100,
            endY: 0,
            headLength: 10
        )
        expectTrue(layout != nil)
        if let layout {
            // Tip at the end; shaft stops behind the tip so it does not stick out.
            expectEqual(layout.tip.x, 100)
            expectEqual(layout.tip.y, 0)
            expectEqual(layout.shaftEnd.x, 90)
            expectEqual(layout.shaftEnd.y, 0)
            expectTrue(layout.left.x < 100)
            expectTrue(layout.right.x < 100)
            expectTrue(layout.left.y * layout.right.y < 0)
            // Shaft end is strictly between start and tip.
            expectTrue(layout.shaftEnd.x > 0 && layout.shaftEnd.x < layout.tip.x)
        }
        expectNil(
            ScreenshotArrowGeometry.layout(startX: 1, startY: 1, endX: 1, endY: 1, headLength: 10)
        )
        expectEqual(ScreenshotStrokeWidth.default.normalized, 0.012)
        expectEqual(ScreenshotStrokeWidth.thin.next, .regular)
        expectEqual(ScreenshotStrokeWidth.bold.previous, .thick)
    }

    private static func screenshotAnnotationMoveAndHitTest() {
        let line = ScreenshotAnnotation(
            kind: .line,
            startX: 0.2,
            startY: 0.2,
            endX: 0.5,
            endY: 0.2,
            lineWidthNormalized: 0.01
        )
        let moved = line.moved(dx: 0.4, dy: 0)
        expectTrue(abs(moved.startX - 0.6) < 0.0001)
        expectTrue(abs(moved.endX - 0.9) < 0.0001)
        let clamped = line.moved(dx: 0.9, dy: 0)
        // maxX 0.5 + 0.5 = 1.0
        expectTrue(abs(clamped.startX - 0.7) < 0.0001)
        expectTrue(abs(clamped.endX - 1.0) < 0.0001)

        expectTrue(ScreenshotAnnotationHitTest.hits(line, x: 0.35, y: 0.2, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(line, x: 0.35, y: 0.4, threshold: 0.02))

        let rect = ScreenshotAnnotation(
            kind: .rectangle,
            startX: 0.1,
            startY: 0.1,
            endX: 0.6,
            endY: 0.6
        )
        expectTrue(ScreenshotAnnotationHitTest.hits(rect, x: 0.1, y: 0.3, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(rect, x: 0.35, y: 0.35, threshold: 0.02))

        let mosaic = ScreenshotAnnotation(
            kind: .mosaic,
            startX: 0.1,
            startY: 0.1,
            endX: 0.6,
            endY: 0.6
        )
        expectTrue(ScreenshotAnnotationHitTest.hits(mosaic, x: 0.1, y: 0.3, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(mosaic, x: 0.35, y: 0.35, threshold: 0.02))
        let movedMosaic = mosaic.moved(dx: 0.8, dy: 0.8)
        expectTrue(abs(movedMosaic.startX - 0.5) < 0.0001)
        expectTrue(abs(movedMosaic.startY - 0.5) < 0.0001)
        expectTrue(abs(movedMosaic.endX - 1.0) < 0.0001)
        expectTrue(abs(movedMosaic.endY - 1.0) < 0.0001)

        let text = ScreenshotAnnotation(
            kind: .text,
            startX: 0.2,
            startY: 0.2,
            endX: 0.5,
            endY: 0.35,
            lineWidthNormalized: 0.04,
            text: "说明"
        )
        expectTrue(ScreenshotAnnotationHitTest.hits(text, x: 0.3, y: 0.25, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(text, x: 0.9, y: 0.9, threshold: 0.02))
        let box = ScreenshotAnnotation.textBoxSize(
            text: "Hello",
            fontSizeNormalized: 0.05,
            selectionWidth: 400,
            selectionHeight: 300
        )
        expectTrue(box.width > 0 && box.width <= 1)
        expectTrue(box.height > 0 && box.height <= 1)

        expectEqual(ScreenshotAnnotation.sequenceLabel(for: 1), "①")
        expectEqual(ScreenshotAnnotation.sequenceLabel(for: 20), "⑳")
        expectEqual(ScreenshotAnnotation.sequenceLabel(for: 21), "(21)")
        let firstText = ScreenshotAnnotation(
            kind: .text,
            startX: 0.1,
            startY: 0.2,
            endX: 0.3,
            endY: 0.3,
            text: "旧文字",
            color: .blue,
            sequenceNumber: 1
        )
        let secondText = ScreenshotAnnotation(
            kind: .text,
            startX: 0.4,
            startY: 0.5,
            endX: 0.6,
            endY: 0.6,
            text: "第二个",
            color: .green,
            sequenceNumber: 3
        )
        expectEqual(ScreenshotAnnotationNumbering.nextNumber(in: [firstText, secondText]), 4)
        let renumbered = ScreenshotAnnotationNumbering.renumber([firstText, secondText])
        expectEqual(renumbered.compactMap(\.sequenceNumber), [1, 2])
        expectEqual(firstText.displayText, "① 旧文字")
        // 矩形、直线、箭头与文字共用一串序号：换工具后接着往下排，画笔和马赛克不带序号。
        let numberedRect = ScreenshotAnnotation(
            kind: .rectangle, startX: 0.1, startY: 0.5, endX: 0.3, endY: 0.7, sequenceNumber: 1
        )
        expectEqual(numberedRect.sequenceNumber, 1)
        expectEqual(ScreenshotAnnotationNumbering.nextNumber(in: [numberedRect]), 2)
        let numberedArrow = ScreenshotAnnotation(
            kind: .arrow, startX: 0.2, startY: 0.5, endX: 0.6, endY: 0.7, sequenceNumber: 2
        )
        let numberedLine = ScreenshotAnnotation(
            kind: .line, startX: 0.2, startY: 0.8, endX: 0.6, endY: 0.8, sequenceNumber: 3
        )
        expectEqual(
            ScreenshotAnnotationNumbering.nextNumber(in: [numberedRect, numberedArrow, numberedLine, secondText]),
            4
        )
        expectNil(ScreenshotAnnotation(
            kind: .pen, startX: 0, startY: 0, endX: 0, endY: 0, sequenceNumber: 5,
            points: [ScreenshotPoint(x: 0.1, y: 0.1), ScreenshotPoint(x: 0.2, y: 0.2)]
        ).sequenceNumber)
        expectNil(ScreenshotAnnotation(
            kind: .mosaic, startX: 0, startY: 0, endX: 0.2, endY: 0.2, sequenceNumber: 5
        ).sequenceNumber)
        // 删掉中间一个后，剩下的按创建顺序重新连续编号。
        expectEqual(
            ScreenshotAnnotationNumbering.renumber([numberedRect, numberedLine, secondText])
                .compactMap(\.sequenceNumber),
            [1, 2, 3]
        )
        if let decoded = try? JSONDecoder().decode(
            ScreenshotAnnotation.self, from: JSONEncoder().encode(numberedArrow)
        ) {
            expectEqual(decoded.sequenceNumber, 2)
        } else {
            expectTrue(false, "numbered arrow must round-trip")
        }
        expectTrue(ScreenshotAnnotationKind.rectangle.drawsSequenceBadge)
        expectFalse(ScreenshotAnnotationKind.text.drawsSequenceBadge)
        // 徽标在起点正上方；贴近选区上边放不下时改到下方。导出画布 y 向上，方向相反。
        let badge = ScreenshotSequenceBadgeGeometry.layout(
            startX: 200, startY: 300, selectionShortSide: 500, lineWidth: 4
        )
        expectEqual(badge.centerX, 200)
        expectTrue(badge.centerY + badge.radius < 300)
        let nearTop = ScreenshotSequenceBadgeGeometry.layout(
            startX: 200, startY: 6, selectionShortSide: 500, lineWidth: 4
        )
        expectTrue(nearTop.centerY - nearTop.radius > 6)
        let exported = ScreenshotSequenceBadgeGeometry.layout(
            startX: 200, startY: 300, selectionShortSide: 500, lineWidth: 4, topEdge: 500, yAxisUp: true
        )
        expectTrue(exported.centerY - exported.radius > 300)
        expectTrue(ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: .yellow))
        expectFalse(ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: .red))
        let edited = firstText.replacingText(
            "编辑后",
            endX: 0.9,
            endY: 0.95,
            lineWidthNormalized: 0.06
        )
        expectEqual(edited.id, firstText.id)
        expectEqual(edited.startX, firstText.startX)
        expectEqual(edited.startY, firstText.startY)
        expectEqual(edited.color, firstText.color)
        expectEqual(edited.sequenceNumber, firstText.sequenceNumber)
        expectEqual(edited.endX, 0.9)
        expectEqual(edited.endY, 0.95)
        expectEqual(edited.displayText, "① 编辑后")

        do {
            let legacy = try JSONDecoder().decode(
                ScreenshotAnnotation.self,
                from: Data(#"{"kind":"text","startX":0.1,"startY":0.2,"endX":0.3,"endY":0.4,"text":"旧版本"}"#.utf8))
            expectNil(legacy.sequenceNumber)
            expectEqual(legacy.displayText, "旧版本")
        } catch {
            expectTrue(false, "legacy text annotation should decode without a number")
        }

        let oldSelection = ScreenshotRect(x: 100, y: 100, width: 200, height: 100)
        let narrowedSelection = ScreenshotRect(x: 150, y: 100, width: 100, height: 100)
        let rebased = ScreenshotAnnotationTransform.rebase(
            [line],
            from: oldSelection,
            to: narrowedSelection
        )[0]
        // Original endpoints remain at screen x=140 and x=200. The first is now clipped.
        expectTrue(abs(rebased.startX - (-0.1)) < 0.0001)
        expectTrue(abs(rebased.endX - 0.5) < 0.0001)
        expectTrue(abs(rebased.startY - line.startY) < 0.0001)
        expectTrue(abs(rebased.lineWidthNormalized - line.lineWidthNormalized) < 0.0001)
        let unmovedClipped = rebased.moved(dx: 0, dy: 0)
        expectTrue(abs(unmovedClipped.startX - rebased.startX) < 0.0001)
        expectTrue(abs(unmovedClipped.endX - rebased.endX) < 0.0001)

        let shorterSelection = ScreenshotRect(x: 100, y: 100, width: 200, height: 50)
        let sizeRebased = ScreenshotAnnotationTransform.rebase(
            [line],
            from: oldSelection,
            to: shorterSelection
        )[0]
        expectTrue(abs(sizeRebased.lineWidthNormalized - 0.02) < 0.0001)

        do {
            let encoded = try JSONEncoder().encode(rebased)
            let decoded = try JSONDecoder().decode(ScreenshotAnnotation.self, from: encoded)
            expectTrue(abs(decoded.startX - (-0.1)) < 0.0001)
            expectTrue(abs(decoded.endX - 0.5) < 0.0001)
        } catch {
            expectTrue(false, "off-canvas annotation coordinates should round-trip")
        }

        // contentPadding must change export canvas size (preview + save stay in sync).
        let pad0 = ScreenshotExportLayout.canvasSize(
            imageWidth: 400,
            imageHeight: 200,
            style: ScreenshotStyle(contentPadding: 0),
            selectionWidthPoints: 200
        )
        let pad40 = ScreenshotExportLayout.canvasSize(
            imageWidth: 400,
            imageHeight: 200,
            style: ScreenshotStyle(contentPadding: 40),
            selectionWidthPoints: 200
        )
        expectEqual(pad0.contentPadding, 0)
        expectEqual(pad40.contentPadding, 80) // 40pt × 2 density
        expectTrue(pad40.width > pad0.width)
        expectTrue(pad40.height > pad0.height)

        expectEqual(TodoFactory.normalizedCategoryPath("  "), "最近待办")
        expectEqual(TodoFactory.normalizedCategoryPath("工作"), "工作")

        let bounds = ScreenshotRect(x: 0, y: 0, width: 1000, height: 800)
        let selection = ScreenshotRect(x: 100, y: 100, width: 200, height: 150)
        let shifted = ScreenshotSelectionMove.move(selection, dx: 50, dy: -20, bounds: bounds)
        expectEqual(shifted.x, 150)
        expectEqual(shifted.y, 80)
        expectEqual(shifted.width, 200)
        expectEqual(shifted.height, 150)

        let edgeClamped = ScreenshotSelectionMove.move(selection, dx: 10_000, dy: 10_000, bounds: bounds)
        expectEqual(edgeClamped.x, 800)
        expectEqual(edgeClamped.y, 650)
        expectEqual(edgeClamped.width, 200)
    }

    private static func scrollingCaptureStitchAlignsKnownScrollDelta() {
        // Content is a tall vertical gradient; viewport strips share known overlap.
        let contentWidth = 64
        let contentHeight = 400
        let viewport = 100
        let scrollA = 0
        let scrollB = 40
        let scrollC = 80

        let stripA = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: scrollA
        )
        let stripB = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: scrollB
        )
        let stripC = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: scrollC
        )

        let delta = ScrollingCaptureOverlap.bestDownwardScrollDelta(previous: stripA, next: stripB)
        expectEqual(delta, scrollB - scrollA)

        // A fast frame still succeeds as long as the documented 16% overlap remains.
        let fastStrip = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: 84
        )
        expectEqual(
            ScrollingCaptureOverlap.bestDownwardScrollDelta(previous: stripA, next: fastStrip),
            84
        )

        let tallA = makeVerticalContentStrip(
            contentWidth: ScrollingCapturePolicy.featureDownsampleWidth,
            contentHeight: 3_000,
            viewportHeight: 1_200,
            scrollY: 0
        )
        let tallB = makeVerticalContentStrip(
            contentWidth: ScrollingCapturePolicy.featureDownsampleWidth,
            contentHeight: 3_000,
            viewportHeight: 1_200,
            scrollY: 900
        )
        expectEqual(
            ScrollingCaptureOverlap.bestDownwardScrollDelta(previous: tallA, next: tallB),
            900
        )

        let cumulativeAnchor = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: 200,
            scrollY: 0
        )
        let subThresholdMove = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: 200,
            scrollY: 1
        )
        let accumulatedMove = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: 200,
            scrollY: 3
        )
        expectNil(
            ScrollingCaptureOverlap.bestDownwardScrollDelta(
                previous: cumulativeAnchor,
                next: subThresholdMove
            )
        )
        expectEqual(
            ScrollingCaptureOverlap.bestDownwardScrollDelta(
                previous: cumulativeAnchor,
                next: accumulatedMove
            ),
            3
        )

        // Fixed top/bottom chrome must not overpower the moving document region.
        let fixedA = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: 0,
            fixedTopRows: 10,
            fixedBottomRows: 10
        )
        let fixedB = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: 40,
            fixedTopRows: 10,
            fixedBottomRows: 10
        )
        expectEqual(
            ScrollingCaptureOverlap.bestDownwardScrollDelta(previous: fixedA, next: fixedB),
            40
        )
        let fixedFooterRows = ScrollingCaptureDiff.stationaryBottomRowCount(fixedA, fixedB)
        expectEqual(fixedFooterRows, 10)
        let blankBottomA = replacingBottomRows(stripA, rowCount: 12, value: 245)
        let blankBottomB = replacingBottomRows(stripB, rowCount: 12, value: 245)
        expectEqual(
            ScrollingCaptureDiff.stationaryBottomRowCount(blankBottomA, blankBottomB),
            0,
            "blank scrollable margins must not be mistaken for a fixed footer"
        )
        let fixedBody = ScrollingCaptureStitcher.extractTopRows(
            fixedA,
            rowCount: viewport - fixedFooterRows
        )
        let fixedNovel = ScrollingCaptureStitcher.extractRows(
            fixedB,
            startRow: viewport - fixedFooterRows - 40,
            rowCount: 40
        )
        let fixedFooter = ScrollingCaptureStitcher.extractBottomRows(
            fixedB,
            rowCount: fixedFooterRows
        )
        let fixedAssembly = try! ScrollingCaptureStitcher.assembleTrustedParts(
            [fixedBody, fixedNovel, fixedFooter]
        ).image
        expectEqual(fixedAssembly.height, viewport + 40)
        expectEqual(
            ScrollingCaptureStitcher.extractBottomRows(fixedAssembly, rowCount: fixedFooterRows),
            fixedFooter
        )
        expectFalse(
            ScrollingCaptureStitcher.extractRows(
                fixedAssembly,
                startRow: viewport - fixedFooterRows,
                rowCount: fixedFooterRows
            ) == fixedFooter,
            "fixed footer must not be repeated at the first seam"
        )

        let result = try! ScrollingCaptureStitcher.stitchVertical([stripA, stripB, stripC])
        expectEqual(result.image.width, contentWidth)
        expectEqual(result.image.height, viewport + (scrollC - scrollA))
        expectFalse(result.truncated)
        expectEqual(result.stripCountUsed, 3)

        // Dense intermediate steps (simulates continuous capture while scrolling).
        var dense: [ScrollingCapturePixelBuffer] = []
        for y in stride(from: 0, through: 80, by: 12) {
            dense.append(
                makeVerticalContentStrip(
                    contentWidth: contentWidth,
                    contentHeight: contentHeight,
                    viewportHeight: viewport,
                    scrollY: y
                )
            )
        }
        let denseResult = try! ScrollingCaptureStitcher.stitchVertical(dense)
        // Continuous capture may drop 1px-level rounding per seam; require full coverage ± small tolerance.
        expectTrue(
            denseResult.image.height >= viewport + 80 - 8
                && denseResult.image.height <= viewport + 80 + 2,
            "dense stitch height \(denseResult.image.height), expected ~\(viewport + 80)"
        )
        expectTrue(denseResult.stripCountUsed >= 2)

        // Capture-time deltas become non-overlapping parts. Final assembly must concatenate them
        // exactly, without a second registration pass or seam pixels being blended together.
        let novelB = ScrollingCaptureStitcher.extractBottomRows(stripB, rowCount: scrollB - scrollA)
        let trustedAssembly = try! ScrollingCaptureStitcher.assembleTrustedParts([stripA, novelB])
        let expectedAssembly = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport + scrollB - scrollA,
            scrollY: scrollA
        )
        expectEqual(trustedAssembly.image, expectedAssembly)

        let red = makeSolidStrip(width: 8, height: 2, r: 220, g: 20, b: 20)
        let blue = makeSolidStrip(width: 8, height: 2, r: 20, g: 20, b: 220)
        expectEqual(
            ScrollingCaptureStitcher.concatenateVertical(red, blue, feather: true),
            try! ScrollingCaptureStitcher.assembleTrustedParts([red, blue]).image
        )

        // Duplicate strip is skipped, not fatal.
        let withDup = try! ScrollingCaptureStitcher.stitchVertical([stripA, stripA, stripB])
        expectEqual(withDup.image.height, viewport + (scrollB - scrollA))
        expectTrue(withDup.stripsSkipped >= 1)

        // Reverse scroll after progress: later upward strip must not re-append content.
        let stripBack = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: scrollA
        )
        let withReverse = try! ScrollingCaptureStitcher.stitchVertical(
            [stripA, stripB, stripC, stripBack]
        )
        expectEqual(withReverse.image.height, viewport + (scrollC - scrollA))
        expectTrue(withReverse.stripsSkipped >= 1)

        // Single strip succeeds.
        let single = try! ScrollingCaptureStitcher.stitchVertical([stripA])
        expectEqual(single.image.height, viewport)
        expectEqual(single.stripCountUsed, 1)

        // Unrelated frames are skipped (no hard append), keep first strip only.
        let noise = makeSolidStrip(width: contentWidth, height: viewport, r: 10, g: 200, b: 30)
        let withNoise = try! ScrollingCaptureStitcher.stitchVertical([stripA, noise])
        expectEqual(withNoise.image.height, viewport)
        expectEqual(withNoise.stripCountUsed, 1)
        expectTrue(withNoise.stripsSkipped >= 1)

        // Empty fails.
        do {
            _ = try ScrollingCaptureStitcher.stitchVertical([])
            expectTrue(false, "expected emptyInput")
        } catch let error as ScrollingCaptureStitchError {
            expectEqual(error, .emptyInput)
        } catch {
            expectTrue(false, "unexpected error \(error)")
        }

        // Truncation when max height is small.
        let truncated = try! ScrollingCaptureStitcher.stitchVertical(
            [stripA, stripB, stripC],
            maxOutputHeight: viewport + 20
        )
        expectTrue(truncated.truncated)
        expectEqual(truncated.image.height, viewport + 20)

        // Align: reverse is contained.
        let canvasAfterDown = try! ScrollingCaptureStitcher.stitchVertical([stripA, stripB]).image
        switch ScrollingCaptureOverlap.align(canvas: canvasAfterDown, next: stripA) {
        case .contained, .identical:
            break
        default:
            expectTrue(false, "scroll-back should be contained/identical, not extend")
        }

        // Jump larger than max novel fraction → unmatched (no hard stitch).
        let stripJump = makeVerticalContentStrip(
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            viewportHeight: viewport,
            scrollY: 90
        )
        switch ScrollingCaptureOverlap.pairwiseAlignment(previous: stripA, next: stripJump) {
        case .unmatched, .extendDown:
            // 90% may be unmatched (preferred) or clamped; must not invent content via hard append.
            break
        case .extendUp, .contained, .identical:
            expectTrue(false, "large jump should not look like reverse/identical")
        }

    }

    /// Viewport into a tall synthetic document where each content row has a unique RGB fingerprint.
    private static func makeVerticalContentStrip(
        contentWidth: Int,
        contentHeight: Int,
        viewportHeight: Int,
        scrollY: Int,
        fixedTopRows: Int = 0,
        fixedBottomRows: Int = 0
    ) -> ScrollingCapturePixelBuffer {
        var rgba = [UInt8](repeating: 0, count: contentWidth * viewportHeight * 4)
        for y in 0..<viewportHeight {
            let isFixed = y < fixedTopRows || y >= viewportHeight - fixedBottomRows
            let contentY = isFixed
                ? contentHeight + y
                : min(contentHeight - 1, scrollY + y)
            // Avoid modular wrap collisions; add horizontal variation for non-zero row variance.
            let r = UInt8(min(255, contentY % 200 + 20))
            let g = UInt8(min(255, (contentY * 2) % 180 + 30))
            let b = UInt8(min(255, contentY / 2 + 40))
            for x in 0..<contentWidth {
                let i = (y * contentWidth + x) * 4
                let xBoost = UInt8(min(40, x % 41))
                rgba[i] = UInt8(min(255, Int(r) + Int(xBoost / 4)))
                rgba[i + 1] = g
                rgba[i + 2] = UInt8(min(255, Int(b) + Int(xBoost / 5)))
                rgba[i + 3] = 255
            }
        }
        return ScrollingCapturePixelBuffer(width: contentWidth, height: viewportHeight, rgba: rgba)
    }

    private static func makeSolidStrip(
        width: Int,
        height: Int,
        r: UInt8,
        g: UInt8,
        b: UInt8
    ) -> ScrollingCapturePixelBuffer {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            rgba[i] = r
            rgba[i + 1] = g
            rgba[i + 2] = b
            rgba[i + 3] = 255
        }
        return ScrollingCapturePixelBuffer(width: width, height: height, rgba: rgba)
    }

    private static func replacingBottomRows(
        _ source: ScrollingCapturePixelBuffer,
        rowCount: Int,
        value: UInt8
    ) -> ScrollingCapturePixelBuffer {
        var rgba = source.rgba
        let startRow = max(0, source.height - rowCount)
        for y in startRow..<source.height {
            for x in 0..<source.width {
                let index = (y * source.width + x) * 4
                rgba[index] = value
                rgba[index + 1] = value
                rgba[index + 2] = value
                rgba[index + 3] = 255
            }
        }
        return ScrollingCapturePixelBuffer(width: source.width, height: source.height, rgba: rgba)
    }

    private static func collageCatalogKeepsLayoutAcrossAspectRatios() {
        // 旧版本保存的模板 ID 仍然有效。
        for legacy in [
            "16x9-1", "16x9-2h", "16x9-3h", "3x4-1", "3x4-2v", "3x4-3v", "3x4-2h",
            "1x1-1", "1x1-4", "1x1-9", "4x3-1", "4x3-2h", "9x16-1", "9x16-2v", "9x16-3v"
        ] {
            expectTrue(CollageTemplateCatalog.template(id: legacy) != nil, "legacy template \(legacy) missing")
        }
        expectEqual(Set(CollageTemplateCatalog.all.map(\.id)).count, CollageTemplateCatalog.all.count)
        for preset in CollageAspectPreset.all {
            let templates = CollageTemplateCatalog.templates(aspectID: preset.id)
            expectEqual(templates.count, CollageLayoutKind.allCases.count)
            expectTrue(templates.allSatisfy { $0.aspect == preset.aspect })
        }
        expectEqual(CollageTemplateCatalog.templateID(switching: "1x1-1l2", toAspectID: "16x9"), "16x9-1l2")
        expectEqual(CollageTemplateCatalog.templateID(switching: "bogus", toAspectID: "3x4"), "3x4-1")
        expectEqual(CollageTemplateCatalog.aspectID(of: "9x16-3v"), "9x16")
        expectEqual(CollageTemplateCatalog.layout(of: "9x16-3v"), .threeRows)
        // 六宫格随画布方向排成 3×2 或 2×3。
        let landscapeSix = CollageTemplateCatalog.template(id: "16x9-6")!
        let portraitSix = CollageTemplateCatalog.template(id: "9x16-6")!
        expectEqual(landscapeSix.slots.count, 6)
        expectTrue(landscapeSix.slots[0].width < landscapeSix.slots[0].height * 2)
        expectEqual(Set(landscapeSix.slots.map(\.x)).count, 3)
        expectEqual(Set(portraitSix.slots.map(\.x)).count, 2)
        // 大图版式的格子正好铺满画布。
        let bigLeft = CollageTemplateCatalog.template(id: "1x1-1l2")!
        let area = bigLeft.slots.reduce(0) { $0 + $1.width * $1.height }
        expectTrue(abs(area - 1) < 0.000_001)
    }

    private static func collageAutoFillSwapAndFitZoom() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let filled = CollageFillPolicy.autoFilled(
            current: [1: a],
            slotCount: 4,
            candidates: [a, b, c, b, d]
        )
        expectEqual(filled, [0: b, 1: a, 2: c, 3: d])
        let short = CollageFillPolicy.autoFilled(current: [:], slotCount: 3, candidates: [a])
        expectEqual(short, [0: a])

        let swapped = CollageFillPolicy.swapped([0: a, 1: b], 0, 1)
        expectEqual(swapped, [0: b, 1: a])
        let moved = CollageFillPolicy.swapped([0: a], 0, 2)
        expectEqual(moved, [2: a])

        // 宽图放进正方形格子：完整显示需要缩到 1/2。
        let fit = CollagePlacementMath.fitZoom(imageWidth: 200, imageHeight: 100, slotWidth: 50, slotHeight: 50)
        expectTrue(abs(fit - 0.5) < 0.000_001)
        expectEqual(CollagePlacementMath.fitZoom(imageWidth: 100, imageHeight: 100, slotWidth: 80, slotHeight: 80), 1)
    }

    private static func collageStylePresetsKeepBackgroundImage() {
        expectEqual(Set(CollageStylePreset.all.map(\.id)).count, CollageStylePreset.all.count)
        let current = CollageStyle(slotSpacing: 3, backgroundImagePath: "/tmp/bg.png")
        for preset in CollageStylePreset.all {
            let applied = preset.applied(to: current)
            expectEqual(applied.backgroundImagePath, "/tmp/bg.png")
            expectTrue(preset.matches(applied))
        }
        expectTrue(CollageStylePreset.all[0].matches(.default))
        expectFalse(CollageStylePreset.all[1].matches(.default))
    }

    private static func collageTemplateCatalogCoversCommonLayouts() {
        let ids = Set(CollageTemplateCatalog.all.map(\.id))
        for required in ["16x9-1", "3x4-3v", "3x4-2h", "1x1-4", "1x1-9", "9x16-3v"] {
            expectTrue(ids.contains(required), "missing template \(required)")
        }
        expectEqual(CollageTemplateCatalog.default.id, "1x1-4")

        for template in CollageTemplateCatalog.all {
            expectTrue(!template.slots.isEmpty, "template \(template.id) has no slots")
            for slot in template.slots {
                expectTrue(slot.x >= 0 && slot.y >= 0, "slot origin out of range in \(template.id)")
                expectTrue(slot.width > 0 && slot.height > 0, "slot size invalid in \(template.id)")
                expectTrue(slot.x + slot.width <= 1.000_001, "slot exceeds width in \(template.id)")
                expectTrue(slot.y + slot.height <= 1.000_001, "slot exceeds height in \(template.id)")
            }
        }
    }

    private static func collageExportSizeUses1080HeightBase() {
        let sixteenNine = CollageExportSize.pixelSize(
            aspect: CollageAspectRatio(width: 16, height: 9),
            scale: .x1
        )
        expectEqual(sixteenNine.width, 1920)
        expectEqual(sixteenNine.height, 1080)

        let square2x = CollageExportSize.pixelSize(
            aspect: CollageAspectRatio(width: 1, height: 1),
            scale: .x2
        )
        expectEqual(square2x.width, 2160)
        expectEqual(square2x.height, 2160)

        let portrait = CollageExportSize.pixelSize(
            aspect: CollageAspectRatio(width: 3, height: 4),
            scale: .x1
        )
        expectEqual(portrait.width, 810)
        expectEqual(portrait.height, 1080)
    }

    private static func collageFillPolicyFillsEmptyThenReplaces() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()
        let e = UUID()

        var assignments: [Int: UUID] = [:]
        assignments = CollageFillPolicy.assignmentsAfterClick(
            current: assignments,
            slotCount: 4,
            selectedSlot: nil,
            recordID: a
        )
        expectEqual(assignments[0], a)

        assignments = CollageFillPolicy.assignmentsAfterClick(
            current: assignments,
            slotCount: 4,
            selectedSlot: nil,
            recordID: b
        )
        expectEqual(assignments[1], b)

        assignments[2] = c
        assignments[3] = d
        assignments = CollageFillPolicy.assignmentsAfterClick(
            current: assignments,
            slotCount: 4,
            selectedSlot: 1,
            recordID: e
        )
        expectEqual(assignments[1], e)

        let f = UUID()
        assignments = CollageFillPolicy.assignmentsAfterClick(
            current: assignments,
            slotCount: 4,
            selectedSlot: nil,
            recordID: f
        )
        expectEqual(assignments[3], f)
    }

    private static func collageTemplateChangeKeepsPrefixAssignments() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let current: [Int: UUID] = [0: a, 1: b, 2: c]
        let next = CollageFillPolicy.reassignForTemplateChange(current: current, newSlotCount: 2)
        expectEqual(next, [0: a, 1: b])
        expectEqual(CollageFillPolicy.reassignForTemplateChange(current: current, newSlotCount: 0), [:])

        let placements: [Int: CollageImagePlacement] = [
            0: CollageImagePlacement(zoom: 2, offsetX: 0.5, offsetY: -0.2),
            2: .identity
        ]
        let kept = CollageFillPolicy.reassignPlacementsForTemplateChange(
            current: placements,
            newSlotCount: 2
        )
        expectEqual(kept[0]?.zoom, 2)
        expectTrue(kept[2] == nil)
    }

    private static func collagePlacementMathCoversAndPans() {
        // Wide image in square slot: cover scale is height-driven.
        let cover = CollagePlacementMath.coverScale(
            imageWidth: 200,
            imageHeight: 100,
            slotWidth: 100,
            slotHeight: 100
        )
        expectEqual(cover, 1)

        let zoomed = CollagePlacementMath.drawSize(
            imageWidth: 200,
            imageHeight: 100,
            slotWidth: 100,
            slotHeight: 100,
            placement: CollageImagePlacement(zoom: 2, offsetX: 0, offsetY: 0)
        )
        expectEqual(zoomed.width, 400)
        expectEqual(zoomed.height, 200)

        let panned = CollagePlacementMath.panned(
            placement: .identity,
            dx: 50,
            dy: 0,
            imageWidth: 200,
            imageHeight: 100,
            slotWidth: 100,
            slotHeight: 100
        )
        // At zoom 1, pan range X = (200-100)/2 = 50 → dx 50 → offsetX 1
        expectEqual(panned.offsetX, 1)
        expectEqual(panned.offsetY, 0)

        // Zoomed out: image smaller than slot must still accept pan.
        let shrunk = CollageImagePlacement(zoom: 0.25)
        let shrunkSize = CollagePlacementMath.drawSize(
            imageWidth: 200,
            imageHeight: 100,
            slotWidth: 100,
            slotHeight: 100,
            placement: shrunk
        )
        // cover=1 → draw 50×25; pan range X = (100-50)/2 = 25
        expectEqual(shrunkSize.width, 50)
        expectEqual(shrunkSize.height, 25)
        let shrunkPan = CollagePlacementMath.panned(
            placement: shrunk,
            dx: 25,
            dy: 0,
            imageWidth: 200,
            imageHeight: 100,
            slotWidth: 100,
            slotHeight: 100
        )
        expectEqual(shrunkPan.offsetX, 1)

        let overZoom = CollagePlacementMath.zoomed(
            placement: CollageImagePlacement(zoom: 6),
            magnification: 2
        )
        expectEqual(overZoom.zoom, CollageImagePlacement.maxZoom)

        let underZoom = CollagePlacementMath.zoomed(
            placement: CollageImagePlacement(zoom: 0.2),
            magnification: 0.1
        )
        expectEqual(underZoom.zoom, CollageImagePlacement.minZoom)
    }

    private static func collageTemplateOrderingPinsFavoritesFirst() {
        let templates = CollageTemplateCatalog.all
        let favorites = ["1x1-9", "16x9-1"]
        let ordered = CollageTemplateOrdering.ordered(templates: templates, favoriteIDs: favorites)
        expectEqual(Array(ordered.prefix(2).map(\.id)), favorites)
        expectEqual(ordered.count, templates.count)
        // Unknown favorite IDs are ignored.
        let withUnknown = CollageTemplateOrdering.ordered(
            templates: templates,
            favoriteIDs: ["missing", "1x1-4"]
        )
        expectEqual(withUnknown.first?.id, "1x1-4")
    }

    private static func collageFavoriteToggleInsertsAtFront() {
        let once = CollageTemplateOrdering.togglingFavorite(id: "a", in: [])
        expectEqual(once, ["a"])
        let twice = CollageTemplateOrdering.togglingFavorite(id: "b", in: once)
        expectEqual(twice, ["b", "a"])
        let remove = CollageTemplateOrdering.togglingFavorite(id: "b", in: twice)
        expectEqual(remove, ["a"])
    }

    private static func collageStyleLayoutAppliesPaddingAndSpacing() {
        let template = CollageTemplateCatalog.template(id: "1x1-4")!
        let style = CollageStyle(slotSpacing: 20, outerPadding: 40)
        let slots = CollageStyleLayout.layoutSlots(
            template: template,
            canvasWidth: 1080,
            canvasHeight: 1080,
            style: style,
            exportScale: .x1
        )
        expectEqual(slots.count, 4)
        // Content area is 1000×1000 after 40px padding; each cell 500 with 20 gap → 480 size, half-gap 10.
        expectEqual(Int(slots[0].x.rounded()), 50) // 40 + 10
        expectEqual(Int(slots[0].y.rounded()), 50)
        expectEqual(Int(slots[0].width.rounded()), 480)
        expectEqual(Int(slots[1].x.rounded()), 550) // 40 + 500 + 10

        let single = CollageTemplateCatalog.template(id: "1x1-1")!
        let singleSlots = CollageStyleLayout.layoutSlots(
            template: single,
            canvasWidth: 1080,
            canvasHeight: 1080,
            style: style,
            exportScale: .x1
        )
        // Single-slot templates ignore inter-slot spacing.
        expectEqual(Int(singleSlots[0].x.rounded()), 40)
        expectEqual(Int(singleSlots[0].width.rounded()), 1000)
    }

    private static func collageStylePreferencesDecodeWhenMissing() {
        expectEqual(AppSettings().collageStyle, .default)
        expectEqual(AppSettings().collageExportScale, .x2)
        expectEqual(AppSettings().lastCollageTemplateID, CollageTemplateCatalog.default.id)

        let json = Data(#"{"retentionDays":30}"#.utf8)
        do {
            let settings = try JSONDecoder().decode(PersistentSettings.self, from: json)
            expectEqual(settings.collageStyle, .default)
            expectEqual(settings.collageExportScale, .x2)
            expectEqual(settings.lastCollageTemplateID, CollageTemplateCatalog.default.id)
            expectEqual(settings.domainSettings.collageStyle.slotSpacing, 0)
        } catch {
            expectTrue(false, "PersistentSettings should decode without collage style fields")
        }

        let styled = CollageStyle(
            slotSpacing: 12,
            slotCornerRadius: 8,
            canvasCornerRadius: 16,
            outerPadding: 10,
            borderWidth: 2,
            borderColor: .black,
            backgroundColor: .white,
            backgroundImagePath: "/tmp/background.png"
        )
        let encoded = PersistentSettings(
            settings: AppSettings(
                collageStyle: styled,
                collageExportScale: .x3,
                lastCollageTemplateID: "1x1-9"
            )
        )
        do {
            let data = try JSONEncoder().encode(encoded)
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data)
            expectEqual(decoded.collageStyle.slotSpacing, 12)
            expectEqual(decoded.collageStyle.slotCornerRadius, 8)
            expectEqual(decoded.collageExportScale, .x3)
            expectEqual(decoded.lastCollageTemplateID, "1x1-9")
        } catch {
            expectTrue(false, "collage preferences should round-trip")
        }
    }

    private static func duplicatePanelShowIsSuppressed() {
        var policy = PanelShowPolicy()

        expectTrue(policy.shouldShow(now: .constant, isVisible: false))
        expectFalse(policy.shouldShow(now: .constant.addingTimeInterval(0.12), isVisible: true))
        expectTrue(policy.shouldShow(now: .constant.addingTimeInterval(0.5), isVisible: true))
    }

    private static func shortcutToggleHidesVisiblePanelAndShowsHiddenPanel() {
        expectEqual(PanelShortcutTogglePolicy.action(isVisible: false), .show)
        expectEqual(PanelShortcutTogglePolicy.action(isVisible: true), .hide)

        // 设置窗口：没打开或被挡住时打开并带到最前，正在使用时才收起。
        expectEqual(PanelShortcutTogglePolicy.action(isVisible: false, isInUse: false), .show)
        expectEqual(PanelShortcutTogglePolicy.action(isVisible: true, isInUse: false), .show)
        expectEqual(PanelShortcutTogglePolicy.action(isVisible: true, isInUse: true), .hide)
    }

    private static func clipboardCardsUseUniformMetrics() {
        let metrics = ClipboardCardPresentation.default

        expectEqual(metrics.width, 220)
        expectEqual(metrics.height, 112)
        expectEqual(metrics.kindBadgeAnchor, .topLeading)
    }

    private static func accessibilityPromptIsOnlyShownOnce() {
        var policy = AccessibilityPromptPolicy()

        expectTrue(policy.shouldPrompt())
        expectFalse(policy.shouldPrompt())
        policy.reset()
        expectTrue(policy.shouldPrompt())
    }

    private static func diagnosticLogFormatsOneLineWithLevelAndCategory() {
        let line = DiagnosticLogPolicy.formatLine(
            date: .constant,
            level: .error,
            category: .hotkey,
            message: "register id=screenshot\nstatus=-9878"
        )
        expectEqual(
            line,
            "2023-11-14T22:13:20Z ERROR  hotkey register id=screenshot status=-9878"
        )
        expectFalse(line.contains("\n"), "log lines must stay single-line")
        expectEqual(
            DiagnosticLogPolicy.exportFileName(date: .constant),
            "PastePlus-diagnostics-20231114-221320.txt"
        )
    }

    private static func diagnosticLogRotatesOnlyWhenCurrentFileWouldExceedLimit() {
        let limit = DiagnosticLogPolicy.currentFileByteLimit
        expectFalse(DiagnosticLogPolicy.shouldRotate(currentFileByteCount: 0, incomingByteCount: 200))
        expectFalse(DiagnosticLogPolicy.shouldRotate(currentFileByteCount: 100, incomingByteCount: 10))
        expectFalse(DiagnosticLogPolicy.shouldRotate(currentFileByteCount: limit, incomingByteCount: 0))
        expectTrue(DiagnosticLogPolicy.shouldRotate(currentFileByteCount: limit, incomingByteCount: 1))
        expectTrue(DiagnosticLogPolicy.shouldRotate(currentFileByteCount: limit - 10, incomingByteCount: 20))
    }

    private static func feedbackMailTemplateRoundTripsThroughMailto() {
        let snapshot = DiagnosticExportSnapshot(
            version: "0.18.9",
            build: "232",
            bundlePath: "/Applications/PastePlus.app",
            macOSVersion: "Version 15.6.1\n(Build 24G90)",
            pid: 1,
            launchedAt: .constant,
            instanceCount: 1,
            accessibilityTrusted: true,
            screenCaptureGranted: false,
            persistenceState: "loaded",
            hotKeyFields: []
        )
        let subject = FeedbackMailPolicy.subject(snapshot: snapshot)
        expectEqual(subject, "PastePlus 反馈 v0.18.9 (232)")
        let attached = FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: true)
        let manual = FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: false)
        expectTrue(attached.contains("类型：Bug / 需求"))
        expectTrue(attached.contains("macOS Version 15.6.1 (Build 24G90) · 辅助功能 ✓ · 屏幕录制 ✗"))
        expectTrue(attached.contains("已作为附件"))
        expectTrue(manual.contains("拖进这封邮件"))
        expectFalse(manual.contains("/Applications/PastePlus.app"), "正文不应带本机路径")

        let body = manual + "\nC++ & 100% ?=#"
        guard let url = FeedbackMailPolicy.mailtoURL(subject: subject, body: body),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            fatalError("mailto 链接生成失败")
        }
        expectEqual(components.scheme, "mailto")
        expectEqual(components.path, "ancient1@agent.qq.com")
        expectFalse(url.absoluteString.contains("+"), "+ 必须编码，避免被邮件客户端当成空格")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        expectEqual(items["subject"], subject)
        expectEqual(items["body"], body)
    }

    private static func diagnosticExportDocumentJoinsHeaderThenOlderThenCurrentLogs() {
        let snapshot = DiagnosticExportSnapshot(
            version: "0.10.0",
            build: "110",
            bundlePath: "/Applications/PastePlus.app",
            macOSVersion: "Version 15.6.1\n(Build 24G90)",
            pid: 4242,
            launchedAt: .constant,
            instanceCount: 1,
            accessibilityTrusted: true,
            screenCaptureGranted: false,
            persistenceState: "loaded",
            hotKeyFields: ["screenshot=⌥⌘S key=1 mods=0x80000"],
            lastHotKeyMessage: "快捷键已应用。"
        )
        expectTrue(snapshot.sessionLogMessage.contains("version=0.10.0"))
        expectTrue(snapshot.sessionLogMessage.contains("screen=false"))
        expectFalse(snapshot.sessionLogMessage.contains("\n"))
        expectEqual(
            snapshot.hotKeysLogMessage,
            "hotkeys screenshot=⌥⌘S key=1 mods=0x80000"
        )

        let document = DiagnosticExportDocument.assemble(
            snapshot: snapshot,
            rotatedLog: "old-line\n",
            currentLog: "new-line",
            legacyLaunchLog: "legacy-line"
        )
        expectTrue(document.contains("=== PastePlus diagnostics ==="))
        expectTrue(document.contains("version=0.10.0"))
        expectTrue(document.contains("macos=Version 15.6.1 (Build 24G90)"))
        expectTrue(document.contains("hotkey.screenshot=⌥⌘S key=1 mods=0x80000"))
        expectTrue(document.contains("hotKeyMessage=快捷键已应用。"))
        expectTrue(document.contains("=== log: app.log.1 ==="))
        expectTrue(document.contains("=== log: app.log ==="))
        expectTrue(document.contains("=== log: launch.log (legacy) ==="))

        let rotatedRange = document.range(of: "=== log: app.log.1 ===")
        let currentRange = document.range(of: "=== log: app.log ===")
        let legacyRange = document.range(of: "=== log: launch.log (legacy) ===")
        guard let rotatedRange, let currentRange, let legacyRange else {
            fatalError("export document missing log section markers")
        }
        expectTrue(rotatedRange.lowerBound < currentRange.lowerBound)
        expectTrue(currentRange.lowerBound < legacyRange.lowerBound)
        expectTrue(document.contains("old-line"))
        expectTrue(document.contains("new-line"))
        expectTrue(document.contains("legacy-line"))

        let emptyCurrent = DiagnosticExportDocument.assemble(
            snapshot: snapshot,
            rotatedLog: nil,
            currentLog: nil,
            legacyLaunchLog: nil
        )
        expectTrue(emptyCurrent.contains("=== log: app.log ==="))
        expectTrue(emptyCurrent.contains("(empty)"))
        expectFalse(emptyCurrent.contains("app.log.1"))
        expectFalse(emptyCurrent.contains("launch.log"))
    }

    private static func diagnosticSessionMarkerReportsOnlyPreviousUncleanExit() {
        let marker = DiagnosticSessionMarker(
            pid: 4242,
            version: "0.26.4",
            build: "349",
            launchedAt: Date(timeIntervalSince1970: 1_766_000_000),
            lastAliveAt: Date(timeIntervalSince1970: 1_766_000_600),
            footprintMB: 812
        )
        guard let data = DiagnosticSessionMarkerPolicy.encode(marker) else {
            fatalError("session marker failed to encode")
        }
        expectEqual(DiagnosticSessionMarkerPolicy.decode(data), marker)
        expectNil(DiagnosticSessionMarkerPolicy.decode(Data("not json".utf8)))

        expectNil(DiagnosticSessionMarkerPolicy.uncleanExitMessage(previous: nil, currentPID: 1))
        expectNil(DiagnosticSessionMarkerPolicy.uncleanExitMessage(previous: marker, currentPID: 4242))
        let message = DiagnosticSessionMarkerPolicy.uncleanExitMessage(previous: marker, currentPID: 5000) ?? ""
        expectTrue(message.contains("pid=4242"))
        expectTrue(message.contains("version=0.26.4 build=349"))
        expectTrue(message.contains("lastAlive=\(DiagnosticLogPolicy.iso8601String(from: marker.lastAliveAt))"))
        expectTrue(message.contains("footprintMB=812"))
    }

    private static func crashReportScanMatchesOwnReportsSinceWatermark() {
        expectTrue(CrashReportScanPolicy.isCrashReportFileName("PastePlus-2026-12-17-091922.ips", processName: "PastePlus"))
        expectTrue(CrashReportScanPolicy.isCrashReportFileName("PastePlus-2026-12-17-091922.000.ips", processName: "PastePlus"))
        expectFalse(CrashReportScanPolicy.isCrashReportFileName("PastePlusCoreBehaviorTests-2026-12-15-104416.ips", processName: "PastePlus"))
        expectFalse(CrashReportScanPolicy.isCrashReportFileName("PastePlus-2026-12-17-091922.diag", processName: "PastePlus"))
        expectFalse(CrashReportScanPolicy.isCrashReportFileName("PastePlus_2026-12-17-091922_Mac.cpu_resource.ips", processName: "PastePlus"))
        expectTrue(CrashReportScanPolicy.isJetsamFileName("JetsamEvent-2026-12-17-224845.ips"))
        expectFalse(CrashReportScanPolicy.isJetsamFileName("Jetsam.ips"))

        let base = Date(timeIntervalSince1970: 1_000)
        let selected = CrashReportScanPolicy.select(
            [
                (name: "new", modifiedAt: base.addingTimeInterval(300)),
                (name: "old", modifiedAt: base.addingTimeInterval(-10)),
                (name: "mid", modifiedAt: base.addingTimeInterval(100)),
                (name: "edge", modifiedAt: base)
            ],
            since: base,
            limit: 5
        )
        expectEqual(selected, ["mid", "new"])
        expectEqual(
            CrashReportScanPolicy.select(
                [(name: "a", modifiedAt: base.addingTimeInterval(1)), (name: "b", modifiedAt: base.addingTimeInterval(2))],
                since: base,
                limit: 1
            ),
            ["b"]
        )
    }

    private static func crashReportSummaryKeepsExceptionStackAndImages() {
        let header = #"{"app_name":"PastePlus","timestamp":"2026-12-17 17:19:40.00 +0800","app_version":"0.26.4","build_version":"349","bug_type":"309","os_version":"macOS 26.7.3 (25G342)","incident_id":"INC-1","name":"PastePlus"}"#
        let body = #"""
        {
          "captureTime" : "2026-12-17 17:19:40.1234 +0800",
          "pid" : 74838,
          "procName" : "PastePlus",
          "exception" : {"type" : "EXC_BAD_ACCESS", "signal" : "SIGSEGV", "subtype" : "KERN_INVALID_ADDRESS at 0x0000000000000010", "codes" : "0x1, 0x10"},
          "termination" : {"namespace" : "SIGNAL", "code" : 11, "indicator" : "Segmentation fault: 11", "byProc" : "exc handler"},
          "asi" : {"libswiftCore.dylib" : ["Fatal error: Unexpectedly found nil\nwhile unwrapping"]},
          "faultingThread" : 2,
          "threads" : [
            {"id" : 1, "queue" : "com.apple.main-thread", "frames" : [{"imageOffset" : 4096, "symbol" : "mach_msg2_trap", "symbolLocation" : 8, "imageIndex" : 1}]},
            {"id" : 2, "frames" : []},
            {"id" : 3, "triggered" : true, "name" : "worker", "frames" : [
              {"imageOffset" : 74565, "imageIndex" : 0},
              {"imageOffset" : 16, "symbol" : "objc_release", "symbolLocation" : 4, "imageIndex" : 1, "sourceFile" : "x.m", "sourceLine" : 9}
            ]}
          ],
          "usedImages" : [
            {"name" : "PastePlus", "uuid" : "aaaa-bbbb", "base" : 4294967296, "arch" : "arm64"},
            {"name" : "libobjc.A.dylib", "uuid" : "cccc-dddd", "base" : 6442450944, "arch" : "arm64e"}
          ]
        }
        """#
        guard let lines = CrashReportSummarizer.summarize(ips: header + "\n" + body) else {
            fatalError("crash summary missing")
        }
        let text = lines.joined(separator: "\n")
        expectTrue(lines[0].contains("captured=2026-12-17 17:19:40.1234 +0800"))
        expectTrue(lines[0].contains("version=0.26.4 build=349"))
        expectTrue(lines[0].contains("pid=74838"))
        expectTrue(text.contains("crash exception type=EXC_BAD_ACCESS signal=SIGSEGV subtype=KERN_INVALID_ADDRESS at 0x0000000000000010"))
        expectTrue(text.contains("indicator=Segmentation fault: 11"))
        expectTrue(text.contains("crash asi libswiftCore.dylib: Fatal error: Unexpectedly found nil while unwrapping"))
        expectTrue(text.contains("crash thread=2 name=worker"))
        expectTrue(text.contains("crash frame #0 PastePlus +0x12345"))
        expectTrue(text.contains("crash frame #1 libobjc.A.dylib +0x10 objc_release + 4 (x.m:9)"))
        expectTrue(text.contains("crash main #0 libobjc.A.dylib +0x1000 mach_msg2_trap + 8"))
        expectTrue(text.contains("crash image PastePlus uuid=aaaa-bbbb base=0x100000000 arch=arm64"))
        expectTrue(text.contains("crash image libobjc.A.dylib uuid=cccc-dddd"))
        expectFalse(lines.contains { $0.contains("\n") })

        let hangHeader = #"{"app_name":"PastePlus","bug_type":"288"}"#
        expectNil(CrashReportSummarizer.summarize(ips: hangHeader + "\n" + body))
        expectNil(CrashReportSummarizer.summarize(ips: "garbage"))

        let manyFrames = (0..<40).map { #"{"imageOffset" : \#($0), "imageIndex" : 0}"# }.joined(separator: ",")
        let longBody = #"{"faultingThread" : 0, "threads" : [{"frames" : [\#(manyFrames)]}], "usedImages" : [{"name" : "PastePlus"}]}"#
        let truncated = CrashReportSummarizer.summarize(ips: header + "\n" + longBody, maxFrames: 5) ?? []
        expectEqual(truncated.filter { $0.hasPrefix("crash frame #") }.count, 5)
        expectTrue(truncated.contains("crash frame … 35 more frames"))
        expectFalse(truncated.contains { $0.hasPrefix("crash main ") })
    }

    private static func jetsamSummaryReportsOnlyKilledOwnProcess() {
        let header = #"{"bug_type":"298","timestamp":"2026-12-17 22:48:45.00 +0800"}"#
        let killed = #"""
        {"date" : "2026-12-17 22:48:45.28 +0800", "largestProcess" : "PastePlus", "processes" : [
          {"name" : "Safari", "pid" : 1, "rpages" : 10},
          {"name" : "PastePlus", "pid" : 74838, "rpages" : 180000, "lifetimeMax" : 200000, "reason" : "per-process-limit"}
        ]}
        """#
        let line = JetsamReportSummarizer.summarize(ips: header + "\n" + killed, processName: "PastePlus") ?? ""
        expectTrue(line.contains("reason=per-process-limit"))
        expectTrue(line.contains("pid=74838 rpages=180000 lifetimeMaxPages=200000"))
        expectTrue(line.contains("date=2026-12-17 22:48:45.28 +0800"))
        expectTrue(line.contains("largestProcess=PastePlus"))

        let survived = #"{"processes" : [{"name" : "PastePlus", "pid" : 74838, "rpages" : 100}]}"#
        expectNil(JetsamReportSummarizer.summarize(ips: header + "\n" + survived, processName: "PastePlus"))
        let crashHeader = #"{"bug_type":"309"}"#
        expectNil(JetsamReportSummarizer.summarize(ips: crashHeader + "\n" + killed, processName: "PastePlus"))
    }

    private static func diagnosticExportAppendsCrashReportsSection() {
        let snapshot = DiagnosticExportSnapshot(
            version: "0.26.4",
            build: "349",
            bundlePath: "/Applications/PastePlus.app",
            macOSVersion: "26.7.3",
            pid: 1,
            launchedAt: Date(timeIntervalSince1970: 0),
            instanceCount: 1,
            accessibilityTrusted: true,
            screenCaptureGranted: true,
            persistenceState: "loaded",
            hotKeyFields: []
        )
        let withoutReports = DiagnosticExportDocument.assemble(
            snapshot: snapshot,
            rotatedLog: nil,
            currentLog: "line",
            legacyLaunchLog: nil
        )
        expectFalse(withoutReports.contains("=== crash reports ==="))

        let document = DiagnosticExportDocument.assemble(
            snapshot: snapshot,
            rotatedLog: nil,
            currentLog: "line",
            legacyLaunchLog: nil,
            crashReports: [["[a.ips] crash report one"], ["[b.ips] jetsam killed"]]
        )
        guard let logRange = document.range(of: "=== log: app.log ==="),
              let crashRange = document.range(of: "=== crash reports ===") else {
            fatalError("export document missing crash section")
        }
        expectTrue(logRange.lowerBound < crashRange.lowerBound)
        expectTrue(document.contains("[a.ips] crash report one\n\n[b.ips] jetsam killed"))
    }

    private static func persistenceLoadStateDiagnosticUsesCaseNamesOnly() {
        expectEqual(PersistenceLoadStateDiagnostic.label(for: .missing), "missing")
        expectEqual(PersistenceLoadStateDiagnostic.label(for: .loaded), "loaded")
        expectEqual(PersistenceLoadStateDiagnostic.label(for: .recoveredFromBackup), "recoveredFromBackup")
        expectEqual(
            PersistenceLoadStateDiagnostic.label(for: .corrupt("~/secret/path")),
            "corrupt"
        )
    }
}

/// 模拟 Illustrator 延迟提供的自定义剪贴板格式。
private final class ClipboardSourceDataProvider: NSObject, NSPasteboardItemDataProvider {
    let data = Data("<svg>editable vectors</svg>".utf8)

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        item.setData(data, forType: type)
    }
}

private final class ClipboardEmptyDataProvider: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
}

/// 模拟首次读取即提供数据并立即使当前剪贴板代数失效的极端竞争场景（复现 `lazy.compactMap(...).first` 第二次下标读取返回 nil 的崩溃条件）。
private final class ClipboardOneShotInvalidatingProvider: NSObject, NSPasteboardItemDataProvider {
    let data: Data
    private(set) var provideCount = 0

    init(data: Data) {
        self.data = data
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        provideCount += 1
        guard provideCount == 1 else { return }
        item.setData(data, forType: type)
        pasteboard?.clearContents()
    }
}

private extension Date {
    static let constant = Date(timeIntervalSince1970: 1_700_000_000)
}

func expectTrue(_ value: Bool, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    guard value else {
        fail(message.isEmpty ? "Expected true" : message, file: file, line: line)
    }
}

func expectFalse(_ value: Bool, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    guard !value else {
        fail(message.isEmpty ? "Expected false" : message, file: file, line: line)
    }
}

func expectNil(_ value: Any?, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    guard value == nil else {
        fail(message.isEmpty ? "Expected nil, got \(String(describing: value))" : message, file: file, line: line)
    }
}

func expectEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    guard lhs == rhs else {
        fail(message.isEmpty ? "Expected \(lhs) to equal \(rhs)" : message, file: file, line: line)
    }
}

private func fail(_ message: String, file: StaticString, line: UInt) -> Never {
    SyncTestLog.current.dump()
    fatalError(message, file: file, line: line)
}

// MARK: - 历史分组、待办、二维码

extension PastePlusCoreBehaviorTests {
    fileprivate static func groupSummary(
        _ name: String,
        updatedAt: Date,
        colorIndex: Int = 0
    ) -> ClipboardGroupSummary {
        ClipboardGroupSummary(
            group: ClipboardGroup(name: name, colorIndex: colorIndex, createdAt: updatedAt, updatedAt: updatedAt),
            memberCount: 1
        )
    }

    static func historyPanelItemsMergeGroupsIntoTimeline() throws {
        let newest = ClipboardRecord.fixture(kind: .text, preview: "newest", createdAt: .constant.addingTimeInterval(30))
        let oldest = ClipboardRecord.fixture(kind: .text, preview: "oldest", createdAt: .constant.addingTimeInterval(10))
        let recent = groupSummary("资料", updatedAt: .constant.addingTimeInterval(25))
        let ancient = groupSummary("旧收藏夹", updatedAt: .constant)

        let all = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .all, records: [newest, oldest], groups: [ancient, recent]))
        expectEqual(all.map(\.id), [.record(newest.id), .record(oldest.id)], "the full timeline shows no folder cards")

        let favorite = ClipboardRecord.fixture(kind: .text, preview: "fav", createdAt: .constant, favoritedAt: .constant.addingTimeInterval(50))
        let favorites = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .favorites, records: [favorite], groups: [ancient, recent]))
        expectEqual(
            favorites.map(\.id),
            [.group(recent.id), .group(ancient.id), .record(favorite.id)],
            "favorites list folders first, newest update first, then loose favorites"
        )

        let searched = HistoryPanelItems.items(HistoryPanelItems.Input(
            filter: .favorites,
            records: [favorite],
            groups: [recent, ancient],
            query: "资料"
        ))
        expectEqual(searched.map(\.id), [.group(recent.id), .record(favorite.id)], "matching folders lead search results")

        let kindOnly = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .text, records: [newest], groups: [recent]))
        expectEqual(kindOnly.map(\.id), [.record(newest.id)], "kind filters show no folder cards")
    }

    static func historyPanelItemsListTodosQRCodesAndExpandedMembers() throws {
        let done = TodoItem(title: "已完成", isCompleted: true, categoryPath: "最近待办", createdAt: .constant.addingTimeInterval(10))
        let open = TodoItem(title: "写周报", detail: "周五前", categoryPath: "最近待办", createdAt: .constant)
        let todos = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .todos, todos: [done, open]))
        expectEqual(todos.map(\.id), [.todo(open.id), .todo(done.id)], "open todos come first")
        let todoSearch = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .todos, todos: [done, open], query: "周五"))
        expectEqual(todoSearch.map(\.id), [.todo(open.id)], "todo search covers details")

        let paste = HistoryPanelItem.todo(open).pasteRecord
        expectEqual(paste?.text, "写周报\n周五前")
        expectFalse(HistoryPanelItem.todo(open).isHistoryRecord, "todo pastes are not history uses")

        let olderQR = QRCodeRecord(content: "https://a.example", imagePath: "/tmp/a.png", createdAt: .constant)
        let newerQR = QRCodeRecord(content: "https://b.example", imagePath: "/tmp/b.png", createdAt: .constant.addingTimeInterval(5))
        let codes = HistoryPanelItems.items(HistoryPanelItems.Input(filter: .qrCodes, qrCodes: [olderQR, newerQR], query: "b.ex"))
        expectEqual(codes.map(\.id), [.qrCode(newerQR.id)])
        expectEqual(HistoryPanelItem.qrCode(newerQR).pasteRecord?.kind, .image)

        let memberRecord = ClipboardRecord.fixture(kind: .text, preview: "member", createdAt: .constant, favoritedAt: .constant)
        let group = groupSummary("组", updatedAt: .constant.addingTimeInterval(100))
        let member = HistoryPanelItem.member(groupID: group.id, record: memberRecord)
        expectEqual(member.id, .member(group: group.id, record: memberRecord.id), "folder grid items keep their own identity")
        expectTrue(member.isHistoryRecord, "pasting from a folder counts as a history use")
        expectNil(HistoryPanelItem.group(group).pasteRecord, "group cards cannot be pasted")
        expectEqual(HistoryFilter.todos.queryKind, .all)
        expectFalse(HistoryFilter.todos.allowsRecordSelection)
        expectTrue(HistoryFilter.favorites.showsGroupCards)
        expectFalse(HistoryFilter.all.showsGroupCards)
    }

    static func historyPanelItemsHoldPlacesForUnfinishedContent() {
        let newest = ClipboardRecord.fixture(kind: .text, preview: "newest", createdAt: .constant.addingTimeInterval(30))
        let oldest = ClipboardRecord.fixture(kind: .text, preview: "oldest", createdAt: .constant.addingTimeInterval(10))
        func incoming(_ title: String, _ kind: ClipboardKind, at offset: TimeInterval) -> IncomingHistoryItem {
            IncomingHistoryItem(
                kind: kind, title: title, source: ClipboardSource(applicationName: "访达", device: .init(id: "a1", name: "MacBook Air")),
                startedAt: .constant.addingTimeInterval(offset)
            )
        }
        var movie = incoming("演示.mp4", .file, at: 20)
        let picture = incoming("一张图片", .image, at: 40)
        func ids(_ records: [ClipboardRecord], _ filter: HistoryFilter = .all, query: String = "") -> [HistoryPanelItemID] {
            HistoryPanelItems.items(.init(filter: filter, records: records, incoming: [movie, picture], query: query)).map(\.id)
        }
        expectEqual(
            ids([newest, oldest]),
            [.incoming(picture.id), .record(newest.id), .incoming(movie.id), .record(oldest.id)],
            "unfinished content sits where it was copied"
        )
        expectEqual(ids([]), [.incoming(picture.id), .incoming(movie.id)])
        expectEqual(ids([], .image), [.incoming(picture.id)])
        for filter in [HistoryFilter.favorites, .text, .link, .todos, .qrCodes] { expectEqual(ids([], filter), []) }
        expectEqual(ids([oldest], query: "演示"), [.incoming(movie.id), .record(oldest.id)], "matches lead search results")
        expectEqual(ids([], query: "air"), [.incoming(picture.id), .incoming(movie.id)], "the other device's name is searchable")

        let item = HistoryPanelItem.incoming(movie)
        expectTrue(item.isLocked)
        expectNil(item.record)
        expectNil(item.pasteRecord, "nothing can be pasted before it has arrived")

        // 传完：记录列出来之前卡片一直占着位置，列出来之后立刻让开。
        let finished = ClipboardRecord.fixture(id: movie.id, kind: .file, preview: "演示.mp4", createdAt: movie.startedAt)
        movie.recordID = finished.id
        expectEqual(ids([newest, oldest])[2], .incoming(movie.id))
        expectEqual(ids([newest, finished, oldest]), [.incoming(picture.id), .record(newest.id), .record(finished.id), .record(oldest.id)])
    }

    private static func sqliteDuplicatesKeepKnownSourceAndLatestTime() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-duplicate-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        defer { store.close() }
        let limits = ClipboardHistoryLimits(retentionDays: 0)
        let air = ClipboardSource.Device(id: "a1", name: "MacBook Air")
        func copy(source: String?, bundle: String? = nil, device: ClipboardSource.Device? = nil, after offset: TimeInterval) throws -> ClipboardRecord? {
            var record = ClipboardRecord.fixture(kind: .text, preview: "同一份", text: "同一份", contentHash: "same", createdAt: .constant.addingTimeInterval(offset))
            record.source = ClipboardSource(applicationName: source, applicationBundleIdentifier: bundle, device: device)
            _ = try store.upsertRecord(record, limits: limits)
            return try store.fetchHistoryPage(HistoryQuery(limit: 10)).records.first
        }
        let wechat = ClipboardSource(applicationName: "微信", applicationBundleIdentifier: "com.tencent.xinWeChat", device: air)
        expectEqual(try copy(source: "微信", bundle: "com.tencent.xinWeChat", device: air, after: 10)?.source, wechat)
        // 同一份内容又被别的工具写进剪贴板一次，这时在用的是 PastePlus 自己，看不出来源。
        let unknown = try copy(source: nil, after: 20)
        expectEqual(unknown?.source, wechat, "an unknown source must not erase a known one")
        expectEqual(unknown?.createdAt, .constant.addingTimeInterval(20))
        // 传完的内容按复制的时间入库。这期间又复制过同一份的话，不能把它往回挪。
        let late = try copy(source: "备忘录", bundle: "com.apple.Notes", after: 5)
        expectEqual(late?.createdAt, .constant.addingTimeInterval(20), "a late arrival must not move a newer copy back")
        expectEqual(late?.source, ClipboardSource(applicationName: "备忘录", applicationBundleIdentifier: "com.apple.Notes"))
        // 那台设备没说是哪个应用，也不能留着上一次的应用。
        expectEqual(try copy(source: nil, device: air, after: 30)?.source, ClipboardSource(device: air), "a known source replaces the old one entirely")

        func search(_ query: String) throws -> Int { try store.fetchHistoryPage(HistoryQuery(query: query, limit: 10)).records.count }
        expectEqual(try search("macbook"), 1, "records can be found by the device they came from")
        _ = try copy(source: "微信", device: air, after: 40)
        expectEqual(try search("微信"), 1)
        expectEqual(try search("macbook"), 1)
        expectEqual(try search("air · 微"), 1, "the label shown in the tooltip is searchable")
        let record = try store.fetchHistoryPage(HistoryQuery(limit: 1)).records[0]
        expectEqual(FuzzySearch.filter([record], query: "macbook").count, 1)
        let group = ClipboardGroup(name: "组", colorIndex: 0, createdAt: .constant)
        try store.createGroup(group, recordIDs: [record.id])
        expectEqual(try store.fetchGroups().first?.previewRecords.first?.source, record.source)
    }

    static func clipboardGroupPaletteRotatesAndNamesGroups() throws {
        expectEqual(ClipboardGroupPalette.nextColorIndex(after: []), 0)
        let latest = ClipboardGroup(name: "b", colorIndex: 7, createdAt: .constant.addingTimeInterval(10))
        let earlier = ClipboardGroup(name: "a", colorIndex: 3, createdAt: .constant)
        expectEqual(ClipboardGroupPalette.nextColorIndex(after: [earlier, latest]), 0, "colors wrap after the last swatch")
        expectEqual(ClipboardGroupPalette.normalized(-1), 7)
        let record = ClipboardRecord.fixture(kind: .text, preview: "  第一行很长很长很长很长很长很长很长很长\n第二行", createdAt: .constant)
        expectEqual(ClipboardGroupPalette.defaultName(for: record), "第一行很长很长很长很长很长很长很", "names keep the first 16 characters of the first line")
        expectEqual(ClipboardGroupPalette.defaultName(for: nil), "新收藏夹")
    }

    private static func withTemporaryStore(_ body: (SQLiteDatabaseStore) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-groups-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteDatabaseStore(databaseURL: directory.appendingPathComponent("database.sqlite3"))
        try store.open()
        defer { store.close() }
        try body(store)
    }

    static func sqliteGroupsStoreMembersAndCascade() throws {
        try withTemporaryStore { store in
            let limits = ClipboardHistoryLimits(retentionDays: 0)
            let first = try ClipboardRecordFactory.record(from: .text("first"), now: .constant)
            let second = try ClipboardRecordFactory.record(from: .text("second"), now: .constant.addingTimeInterval(1))
            _ = try store.upsertRecord(first, limits: limits)
            _ = try store.upsertRecord(second, limits: limits)

            let topic = ClipboardGroup(name: "主题", colorIndex: 2, createdAt: .constant.addingTimeInterval(5))
            let other = ClipboardGroup(name: "其他", colorIndex: 4, createdAt: .constant.addingTimeInterval(6))
            try store.createGroup(topic, recordIDs: [second.id, first.id, UUID()])
            try store.createGroup(other, recordIDs: [first.id])

            var groups = try store.fetchGroups()
            expectEqual(groups.map(\.group.name), ["其他", "主题"])
            let topicSummary = groups.first { $0.id == topic.id }
            expectEqual(topicSummary?.memberCount, 2, "unknown records are skipped")
            expectEqual(topicSummary?.previewRecords.map(\.id), [second.id, first.id], "members keep the order they were added in")
            expectEqual(try store.fetchGroupMembershipIndex()[first.id], [topic.id, other.id], "a record can join several groups")

            try store.setGroupMembership(recordIDs: [first.id], groupID: topic.id, isMember: false, date: .constant.addingTimeInterval(20))
            expectEqual(try store.fetchGroupMembers(groupID: topic.id, limit: 10).map(\.id), [second.id])

            try store.updateGroup(id: topic.id, name: "  新名字 ", colorIndex: 9, date: .constant.addingTimeInterval(30))
            groups = try store.fetchGroups()
            expectEqual(groups.first?.group.name, "新名字", "renaming moves the folder to the front")
            expectEqual(groups.first?.group.colorIndex, 1)

            let favorites = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 10))
            expectEqual(Set(favorites.records.map(\.id)), [first.id, second.id], "putting records in a folder favorites them")
            let loose = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, excludingFolderMembers: true, limit: 10))
            expectTrue(loose.records.isEmpty, "loose favorites leave out records still in a folder")

            try store.setFavorite(id: first.id, date: nil)
            expectEqual(try store.fetchGroupMembershipIndex()[first.id], nil, "unfavoriting removes a record from every folder")
            try store.setGroupMembership(recordIDs: [first.id], groupID: other.id, isMember: true, date: .constant.addingTimeInterval(32))

            try store.deleteRecord(id: second.id)
            expectEqual(try store.fetchGroups().first { $0.id == topic.id }?.memberCount, 0, "deleting a record removes its memberships")

            try store.deleteGroup(id: other.id)
            let afterDelete = try store.fetchHistoryPage(HistoryQuery(favoritesOnly: true, limit: 10))
            expectEqual(afterDelete.records.map(\.id), [first.id], "deleting a folder keeps its records as favorites")
            expectEqual(try store.fetchGroupMembershipIndex()[first.id], nil)
        }
    }

    static func sqliteGroupedRecordsAreProtectedFromCleanup() throws {
        try withTemporaryStore { store in
            let roomy = ClipboardHistoryLimits(retentionDays: 0)
            let grouped = try ClipboardRecordFactory.record(from: .text("grouped"), now: .constant)
            let loose = try ClipboardRecordFactory.record(from: .text("loose"), now: .constant.addingTimeInterval(1))
            _ = try store.upsertRecord(grouped, limits: roomy)
            _ = try store.upsertRecord(loose, limits: roomy)
            try store.createGroup(ClipboardGroup(name: "保留", colorIndex: 0), recordIDs: [grouped.id])

            let tight = ClipboardHistoryLimits(retentionDays: 0, maximumRecordCount: 1)
            let newest = try ClipboardRecordFactory.record(from: .text("newest"), now: .constant.addingTimeInterval(2))
            _ = try store.upsertRecord(newest, limits: tight)
            let remaining = Set(try store.fetchHistoryPage(HistoryQuery(limit: 10)).records.map(\.id))
            expectEqual(remaining, [grouped.id, newest.id], "folder records do not count against the record budget")

            let keep = HistoryDeletion.all(includingFavorites: false)
            expectEqual(try store.deletionCount(keep), 1)
            expectEqual(try store.deleteRecords(keep), 1)
            expectEqual(try store.fetchHistoryPage(HistoryQuery(limit: 10)).records.map(\.id), [grouped.id], "plain clearing keeps folder records")
            expectEqual(try store.fetchGroups().count, 1)

            let favoritesOnly = HistoryDeletion(favoritesOnly: true, includingFavorites: true)
            expectEqual(try store.deletionCount(favoritesOnly), 1)
            _ = try store.deleteRecords(favoritesOnly)
            expectEqual(try store.fetchGroups().count, 0, "clearing all favorites also removes the folders")
        }
    }

    static func sqliteCollectingUpsertAddsToGroupAndKeepsDuplicates() throws {
        try withTemporaryStore { store in
            let limits = ClipboardHistoryLimits(retentionDays: 0)
            let group = ClipboardGroup(name: "收集", colorIndex: 0, createdAt: .constant)
            try store.createGroup(group, recordIDs: [])

            let first = try ClipboardRecordFactory.record(from: .text("collected"), now: .constant.addingTimeInterval(1))
            _ = try store.upsertRecord(first, limits: limits, addingToGroup: group.id)
            let duplicate = try ClipboardRecordFactory.record(from: .text("collected"), now: .constant.addingTimeInterval(9))
            _ = try store.upsertRecord(duplicate, limits: limits)

            let members = try store.fetchGroupMembers(groupID: group.id, limit: 10)
            expectEqual(members.map(\.id), [first.id], "copying the same content again keeps its group membership")
            let summary = try store.fetchGroups().first
            expectEqual(summary?.memberCount, 1)
            expectEqual(summary?.group.updatedAt, Date.constant.addingTimeInterval(1), "collecting moves the folder forward")
            expectTrue(members.first?.isFavorite == true, "collected copies are favorites")
        }
    }
}

extension PastePlusCoreBehaviorTests {
    static func themeSurfaceSolidityIsPerThemeAndPersists() throws {
        expectEqual(ThemeSurfaceOpacity.alpha(0.58, solidity: 0), 0.58)
        expectEqual(ThemeSurfaceOpacity.alpha(0.5, solidity: 0.5), 0.75)
        expectEqual(ThemeSurfaceOpacity.alpha(0.2, solidity: 1), 1)
        expectEqual(ThemeSurfaceOpacity.clamped(.nan), 0)
        expectEqual(ThemeSurfaceOpacity.clamped(3), 1)

        var settings = AppSettings()
        settings.theme = .glass
        settings.surfaceSolidity = 0.6
        settings.theme = .ink
        expectEqual(settings.surfaceSolidity, 0, "each theme keeps its own value")
        settings.theme = .glass
        expectEqual(settings.surfaceSolidity, 0.6)

        var changed = settings
        changed.surfaceSolidity = 0.8
        expectTrue(AppSettingsChange(previous: settings, next: changed).themeChanged, "changing opacity re-applies the theme")

        let data = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data).domainSettings
        expectEqual(decoded.themeSurfaceSolidity, [.glass: 0.6])

        let legacy = try JSONDecoder().decode(PersistentSettings.self, from: Data("{}".utf8)).domainSettings
        expectEqual(legacy.themeSurfaceSolidity, [:], "older settings keep the theme's own opacity")
    }

    static func appLanguageResolutionAndPersistence() throws {
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant-TW"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant-HK"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-TW"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-HK"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-MO"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh_TW"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh_Hant_HK"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-CHT"]), .zhHant)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-TW"]), .zhHans)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-CHS"]), .zhHans)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-CN"]), .zhHans)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["zh"]), .zhHans)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["en-US", "zh-Hans"]), .en)
        expectEqual(AppLanguage.system.resolved(preferredLanguages: ["ja-JP", "fr-FR"]), .en)
        expectEqual(AppLanguage.zhHans.resolved(preferredLanguages: ["en-US"]), .zhHans)
        expectEqual(AppLanguage.zhHant.resolved(preferredLanguages: ["en-US"]), .zhHant)
        expectEqual(AppLanguage.zhHant.resolved(preferredLanguages: ["zh-Hans"]), .zhHant)
        expectEqual(AppLanguage.en.resolved(preferredLanguages: ["zh-Hans"]), .en)

        expectEqual(AppLanguage.zhHans.displayName, "简体中文")
        expectEqual(AppLanguage.zhHant.displayName, "繁體中文")
        expectEqual(AppLanguage.en.displayName, "English")
        expectEqual(AppLanguage.zhHans.compactDisplayName, "简体中文")
        expectEqual(AppLanguage.zhHant.compactDisplayName, "繁體中文")
        expectEqual(AppLanguage.en.compactDisplayName, "English")

        for lang in AppLanguage.allCases {
            var settings = AppSettings()
            settings.language = lang
            let data = try JSONEncoder().encode(PersistentSettings(settings: settings))
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: data).domainSettings
            expectEqual(decoded.language, lang)
        }
        let zhHantDecoded = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"language":"zh-Hant"}"#.utf8)).domainSettings
        expectEqual(zhHantDecoded.language, .zhHant)

        let legacy = try JSONDecoder().decode(PersistentSettings.self, from: Data("{}".utf8)).domainSettings
        expectEqual(legacy.language, .system, "older settings default language to system")

        let base = AppSettings()
        var switched = base
        switched.language = .en
        expectTrue(AppSettingsChange(previous: base, next: switched).languageChanged)
        var switchedHant = base
        switchedHant.language = .zhHant
        expectTrue(AppSettingsChange(previous: base, next: switchedHant).languageChanged)
        expectFalse(AppSettingsChange(previous: base, next: base).languageChanged)
    }

    static func localizedCoreStringsFollowResolvedLanguage() {
        let snapshot = DiagnosticExportSnapshot(
            version: "0.24.0",
            build: "100",
            bundlePath: "/Applications/PastePlus.app",
            macOSVersion: "15.0",
            pid: 1234,
            launchedAt: Date(timeIntervalSince1970: 1_700_000_000),
            instanceCount: 1,
            accessibilityTrusted: true,
            screenCaptureGranted: true,
            persistenceState: "sqlite",
            hotKeyFields: []
        )

        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(HotKeySlot.history.settingsTitle, "History")
            expectEqual(HotKeySlot.previousScreenshotRegion.settingsTitle, "Prev Region")
            expectEqual(HotKeySlot.nextScreenshotRegion.settingsTitle, "Next Region")
            expectEqual(HotKeySlot.favorite.settingsTitle, "Favorite")
            expectEqual(MenuBarPresentation.default.accessibilityDescription, "PastePlus Clipboard History & Todos")
            expectEqual(MenuBarDropdownTab.allCases.map(\.title), ["All", "Favorites", "Text", "Links", "Images", "Todos", "QR"])
            expectEqual(TodoFactory.displayCategoryPath("最近待办"), "Recent Todos")
            expectEqual(TodoFactory.normalizedCategoryPath("Recent Todos"), "最近待办")
            expectEqual(ScreenRecordQuality.high.displayName, "High")
            expectEqual(ScreenshotAnnotationColor.presets.first?.title, "Red")
            expectEqual(CollageStylePreset.all.first?.title, "Seamless")
            expectEqual(CollageLayoutKind.twoColumns.title, "2 Cols")
            expectEqual(CollageLayoutKind.bigLeftTwoRight.title, "1L + 2R")
            expectTrue(FeedbackMailPolicy.subject(snapshot: snapshot).contains("PastePlus Feedback"))
            expectTrue(FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: true).contains("Steps to Reproduce"))
            expectEqual(AppLinks.changelogURL.absoluteString, "https://pasteplus.akang.store/en/changelog")
        }

        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(HotKeySlot.history.settingsTitle, "历史")
            expectEqual(TodoFactory.displayCategoryPath("最近待办"), "最近待办")
            expectEqual(MenuBarDropdownTab.allCases.map(\.title), ["全部", "收藏", "文本", "链接", "图片", "待办", "二维码"])
            expectEqual(ScreenRecordQuality.high.displayName, "高")
            expectEqual(ScreenshotAnnotationColor.presets.first?.title, "红色")
            expectEqual(CollageStylePreset.all.first?.title, "无缝")
            expectTrue(FeedbackMailPolicy.subject(snapshot: snapshot).contains("PastePlus 反馈"))
            expectEqual(AppLinks.changelogURL.absoluteString, "https://pasteplus.akang.store/changelog")
            expectEqual(L("简体", "繁體", "EN"), "简体")
        }

        AppLocalization.withResolvedLanguage(.zhHant) {
            expectEqual(HotKeySlot.history.settingsTitle, "歷史")
            expectEqual(HotKeySlot.favorite.settingsTitle, "收藏／取消收藏")
            expectEqual(TodoFactory.displayCategoryPath("最近待办"), "最近待辦")
            expectEqual(TodoFactory.normalizedCategoryPath("最近待辦"), "最近待办")
            expectEqual(MenuBarPresentation.default.accessibilityDescription, "PastePlus 複製歷史與待辦")
            expectEqual(MenuBarDropdownTab.allCases.map(\.title), ["全部", "收藏", "文字", "連結", "圖片", "待辦", "二維碼"])
            expectEqual(ScreenRecordQuality.high.displayName, "高")
            expectEqual(ScreenshotAnnotationColor.presets.first?.title, "紅色")
            expectEqual(CollageStylePreset.all.first?.title, "無縫")
            expectEqual(CollageLayoutKind.twoColumns.title, "左右兩分")
            expectEqual(CollageLayoutKind.bigLeftTwoRight.title, "左一右二")
            expectTrue(FeedbackMailPolicy.subject(snapshot: snapshot).contains("意見回饋"))
            let mailBody = FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: false)
            expectTrue(mailBody.contains("重現步驟"))
            expectTrue(mailBody.contains("Finder"))
            expectTrue(mailBody.contains("輔助使用"))
            expectTrue(mailBody.contains("螢幕錄製"))
            expectEqual(AppLinks.changelogURL.absoluteString, "https://pasteplus.akang.store/changelog")
            expectEqual(AppLinks.userGuideURL.absoluteString, "https://pasteplus.akang.store")
            expectEqual(L("简体", "繁體", "EN"), "繁體")
        }

        // TraditionalChineseConverter terminology & disambiguation checks
        expectEqual(TraditionalChineseConverter.convert("剪贴板默认设置快捷键"), "剪貼簿預設設定快速鍵")
        expectEqual(TraditionalChineseConverter.convert("打开文件夹里的文件"), "開啟資料夾裡的檔案")
        expectEqual(TraditionalChineseConverter.convert("屏幕鼠标光标粘贴撤销"), "螢幕滑鼠游標貼上復原")
        expectEqual(TraditionalChineseConverter.convert("界面画面面板页面桌面"), "介面畫面面板頁面桌面")
        expectEqual(TraditionalChineseConverter.convert("发送发现触发"), "傳送發現觸發")
        expectEqual(TraditionalChineseConverter.convert("只读只有"), "只讀只有")
        expectEqual(TraditionalChineseConverter.convert("干净干扰"), "乾淨干擾")
        expectEqual(TraditionalChineseConverter.convert("手表列表表格"), "手錶列表表格")
        expectEqual(TraditionalChineseConverter.convert("访达辅助功能反馈"), "Finder輔助使用意見回饋")
    }

    #if PASTEPLUS_DEBUG_TOOLS
    static func launchOptionsParsingAndSafetyGuards() {
        let env = [
            "PASTEPLUS_DATA_DIR": "/tmp/env-dir",
            "PASTEPLUS_NO_HOTKEYS": "1",
            "PASTEPLUS_DEMO_SEED": "showcase",
            "PASTEPLUS_CONTROL_PLANE": "true"
        ]
        let parsed = LaunchOptions.parse(
            arguments: [
                "PastePlus",
                "--data-dir", "/tmp/cli-dir",
                "--instance-id=custom-1",
                "--no-clipboard-monitor",
                "--no-updates",
                "--no-status-item",
                "--reset-seed",
                "--allow-self-snap"
            ],
            environment: env
        )
        expectEqual(parsed.dataDirectoryOverride, "/tmp/cli-dir")
        expectEqual(parsed.instanceID, "custom-1")
        expectTrue(parsed.disableHotKeys)
        expectTrue(parsed.disableClipboardMonitor)
        expectTrue(parsed.disableUpdates)
        expectTrue(parsed.disableStatusItem)
        expectTrue(parsed.enableControlPlane)
        expectTrue(parsed.allowSelfSnap)
        expectEqual(parsed.demoSeedProfile, "showcase")
        expectTrue(parsed.resetSeed)
        expectTrue(parsed.requiresIsolatedDataDirectory)
        expectNil(parsed.pasteboardName)
        expectFalse(parsed.syncLoopbackOnly)

        let sync = LaunchOptions.parse(arguments: ["PastePlus", "--pasteboard", "test-a", "--sync-loopback"], environment: [:])
        expectEqual(sync.pasteboardName, "test-a")
        expectTrue(sync.syncLoopbackOnly)
        let syncEnvironment = LaunchOptions.parse(
            arguments: ["PastePlus", "--pasteboard=test-b"], environment: ["PASTEPLUS_PASTEBOARD": "test-a", "PASTEPLUS_SYNC_LOOPBACK": "1"]
        )
        expectEqual(syncEnvironment.pasteboardName, "test-b")
        expectTrue(syncEnvironment.syncLoopbackOnly)

        let plain = LaunchOptions.parse(arguments: ["PastePlus", "--no-hotkeys"], environment: [:])
        expectEqual(plain.dataDirectoryOverride, nil)
        expectEqual(plain.instanceID, "default")
        expectFalse(plain.requiresIsolatedDataDirectory)

        let blankSeed = LaunchOptions.parse(arguments: ["PastePlus", "--demo-seed", "  "], environment: [:])
        expectEqual(blankSeed.demoSeedProfile, nil)

        // Derived instance ID when --data-dir is given without --instance-id.
        let derivedA = LaunchOptions.parse(arguments: ["PastePlus", "--data-dir=/tmp/a"], environment: [:])
        let derivedB = LaunchOptions.parse(arguments: ["PastePlus", "--data-dir=/tmp/b"], environment: [:])
        expectTrue(derivedA.instanceID.hasPrefix("dir-"))
        expectTrue(derivedA.instanceID != derivedB.instanceID)

        expectEqual(DemoSeedProfile.resolvedLanguage(for: "showcase"), .zhHans)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh-Hans"), .zhHans)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh-hant"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh_hant"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh-tw"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh_tw"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh-hk"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "zh_hk"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "traditional"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "showcase-zh-hant"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "showcase-tw"), .zhHant)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "showcase-en"), .en)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: "en"), .en)
        expectEqual(DemoSeedProfile.resolvedLanguage(for: " English "), .en)
    }

    static func debugDataDirectoryPolicyProtectsProductionData() {
        let production = ["/Users/me/Library/Application Support/PastePlus", "/Users/me/Library/Application Support/ClipboardTodoMac"]
        func verdict(
            _ path: String,
            exists: Bool = true,
            isDirectory: Bool = true,
            owned: Bool = true,
            entries: [String] = []
        ) -> DebugDataDirectoryPolicy.Verdict {
            DebugDataDirectoryPolicy.verdict(
                candidatePath: path,
                productionPaths: production,
                exists: exists,
                isDirectory: isDirectory,
                ownedByCurrentUser: owned,
                entryNames: entries
            )
        }

        // 正式目录本身、它的上级（会把正式数据当成调试数据清掉）和它的下级都拒绝。
        expectEqual(verdict("/Users/me/Library/Application Support/PastePlus", entries: ["database.sqlite3"]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support/PastePlus/", entries: [DebugDataDirectoryPolicy.markerFileName]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support", entries: ["PastePlus"]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me", entries: ["Library"]), .refuseOverlapsProduction)
        expectEqual(verdict("/", entries: ["Users"]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support/PastePlus/debug", exists: false), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support/ClipboardTodoMac"), .refuseOverlapsProduction)
        // macOS 默认 APFS 大小写不敏感：不同大小写也不能绕过正式目录保护。
        expectEqual(verdict("/Users/me/Library/Application Support/pasteplus", entries: ["database.sqlite3"]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support/pasteplus/debug", exists: false), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/library/application support", entries: ["PastePlus"]), .refuseOverlapsProduction)
        expectEqual(verdict("/Users/me/Library/Application Support/clipboardtodomac", exists: false), .refuseOverlapsProduction)
        // 名字相近但不是同一目录。
        expectEqual(verdict("/Users/me/Library/Application Support/PastePlus Debug", exists: false), .claim)
        expectFalse(DebugDataDirectoryPolicy.overlaps("/a/bc", "/a/b"))

        // 目录包含检查：严格在根目录内，大小写无关，且不被相近前缀绕过。
        expectTrue(DebugDataDirectoryPolicy.contains("/tmp/pp/Images/a.png", inside: "/tmp/pp"))
        expectTrue(DebugDataDirectoryPolicy.contains("/tmp/PP/Images/a.png", inside: "/tmp/pp"))
        expectFalse(DebugDataDirectoryPolicy.contains("/tmp/pp", inside: "/tmp/pp"))
        expectFalse(DebugDataDirectoryPolicy.contains("/tmp/pp2/a.png", inside: "/tmp/pp"))
        expectFalse(DebugDataDirectoryPolicy.contains("Images/a.png", inside: "/tmp/pp"))

        // 新目录、空目录可以接管；带标记的目录直接使用。
        expectEqual(verdict("/tmp/pp-debug", exists: false), .claim)
        expectEqual(verdict("/tmp/pp-debug", entries: [".DS_Store"]), .claim)
        expectEqual(verdict("/tmp/pp-debug", entries: [DebugDataDirectoryPolicy.markerFileName, "database.sqlite3"]), .use)
        // 别人的目录、文件、非空且不是调试版建的目录都拒绝。
        expectEqual(verdict("/tmp/pp-debug", owned: false, entries: [DebugDataDirectoryPolicy.markerFileName]), .refuseNotOwned)
        expectEqual(verdict("/tmp/pp-debug", isDirectory: false), .refuseNotDirectory)
        expectEqual(verdict("/Users/me/Desktop/PastePlus-backup", entries: ["database.sqlite3", "Images"]), .refuseForeignContents)

        // 重置删除所有数据文件（包括备份和迁移残留），保留运行期文件、日志和标记。
        let removable = DebugDataDirectoryPolicy.removableEntryNames([
            "database.sqlite3", "database.sqlite3-wal", "database.sqlite3.bak",
            "database.sqlite3.migrating-1-wal", "Images", "run", "Logs", DebugDataDirectoryPolicy.markerFileName
        ])
        expectEqual(Set(removable), ["database.sqlite3", "database.sqlite3-wal", "database.sqlite3.bak", "database.sqlite3.migrating-1-wal", "Images"])
    }

    static func controlPlaneProtocolRoundTrips() throws {
        let request = ControlRPCRequest(
            id: .string("req-1"),
            token: "secret-token",
            method: "panel.show",
            params: [
                "panel": .string("history"),
                "autoHide": .bool(false),
                "count": .int(3)
            ]
        )
        let encoded = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(ControlRPCRequest.self, from: encoded)
        expectEqual(decoded, request)

        // JSON-RPC 2.0 也允许数字 id，响应原样带回。
        let numeric = try JSONDecoder().decode(
            ControlRPCRequest.self,
            from: Data(#"{"jsonrpc":"2.0","id":7,"token":"t","method":"state.dump"}"#.utf8)
        )
        expectEqual(numeric.id, .int(7))

        let response = ControlRPCResponse.success(
            id: numeric.id,
            result: .object([
                "ok": .bool(true),
                "windows": .array([.int(101), .int(102)])
            ])
        )
        let respData = try JSONEncoder().encode(response)
        let respDecoded = try JSONDecoder().decode(ControlRPCResponse.self, from: respData)
        expectEqual(respDecoded, response)
        expectTrue(String(decoding: respData, as: UTF8.self).contains(#""id":7"#))
    }

    static func secretRedactorMasksSensitiveTokensOnly() {
        let safe = SecretRedactor.redact("PastePlus 剪贴板历史 https://pasteplus.akang.store #6366F1")
        expectFalse(safe.didRedact)
        expectEqual(safe.text, "PastePlus 剪贴板历史 https://pasteplus.akang.store #6366F1")

        let apiKey = SecretRedactor.redact("key=sk-proj-1234567890abcdefghij")
        expectTrue(apiKey.didRedact)
        expectTrue(apiKey.text.contains("[REDACTED:API_KEY]"))
        expectFalse(apiKey.text.contains("sk-proj-"))

        let bearer = SecretRedactor.redact("Authorization: Bearer abcdef1234567890.xyz")
        expectTrue(bearer.didRedact)
        expectTrue(bearer.text.contains("Bearer [REDACTED:TOKEN]"))

        let jwt = SecretRedactor.redact("token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c")
        expectTrue(jwt.didRedact)
        expectTrue(jwt.text.contains("[REDACTED:JWT]"))

        // 被截断、没有 END 标记的私钥片段也要遮住。
        let truncatedKey = SecretRedactor.redact("note\n-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ")
        expectTrue(truncatedKey.didRedact)
        expectEqual(truncatedKey.text, "note\n[REDACTED:PRIVATE_KEY]")
    }

    static func secretRedactorSearchPreviewDoesNotLeakSecrets() {
        let secret = "deploy key sk-proj-ABCDEFGHIJKLMNOPQRSTUV for staging"
        // 查询只命中密钥本身：不返回这条记录，否则可以逐字符试探出密钥。
        expectEqual(SecretRedactor.searchResultPreview(fullText: secret, query: "sk-proj-ABC", sourceApplicationName: "Notes")?.text, nil)
        // 纯密钥记录不能被 `[REDACTED:...]` 占位词本身的子序列命中（防侧信道探测）。
        let pureKey = "sk-proj-ABCDEFGHIJKLMNOPQRSTUV"
        for probe in ["api", "key", "redacted", "de", "ak", "r"] {
            expectEqual(SecretRedactor.searchResultPreview(fullText: pureKey, query: probe, sourceApplicationName: nil)?.text, nil)
        }
        let pureJWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        for probe in ["jwt", "redacted"] {
            expectEqual(SecretRedactor.searchResultPreview(fullText: pureJWT, query: probe, sourceApplicationName: nil)?.text, nil)
        }
        let purePrivateKey = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU"
        for probe in ["private", "key", "redacted"] {
            expectEqual(SecretRedactor.searchResultPreview(fullText: purePrivateKey, query: probe, sourceApplicationName: nil)?.text, nil)
        }
        // Bearer 前缀属于可见文本，仍可命中；但 token 本身和占位词不可命中。
        let bearerHeader = "Authorization: Bearer abcdef1234567890.xyz"
        expectEqual(SecretRedactor.searchResultPreview(fullText: bearerHeader, query: "Bearer", sourceApplicationName: nil)?.text, "Authorization: Bearer [REDACTED:TOKEN]")
        expectEqual(SecretRedactor.searchResultPreview(fullText: bearerHeader, query: "Authorization", sourceApplicationName: nil)?.text, "Authorization: Bearer [REDACTED:TOKEN]")
        for probe in ["token", "redacted", "abcdef"] {
            expectEqual(SecretRedactor.searchResultPreview(fullText: bearerHeader, query: probe, sourceApplicationName: nil)?.text, nil)
        }
        // 查询命中可见内容或来源应用：返回脱敏后的摘要。
        let visible = SecretRedactor.searchResultPreview(fullText: secret, query: "staging", sourceApplicationName: "Notes")
        expectEqual(visible?.text, "deploy key [REDACTED:API_KEY] for staging")
        expectEqual(visible?.didRedact, true)
        expectTrue(SecretRedactor.searchResultPreview(fullText: secret, query: "notes", sourceApplicationName: "Notes") != nil)
        // 空查询（列出最近记录）照常返回脱敏摘要。
        expectTrue(SecretRedactor.searchResultPreview(fullText: secret, query: "", sourceApplicationName: nil) != nil)

        // 先脱敏再截断：截断位置落在密钥中间时也不会留下残片。
        let long = String(repeating: "a", count: 230) + " sk-proj-ABCDEFGHIJKLMNOPQRSTUV"
        let truncated = SecretRedactor.searchResultPreview(fullText: long, query: "", sourceApplicationName: nil, limit: 240)
        expectEqual(truncated?.text.contains("sk-proj"), false)
        expectEqual(truncated?.text.count, 240)

        // 不含密钥的记录不受影响。
        let plain = SecretRedactor.searchResultPreview(fullText: "周会纪要", query: "周会", sourceApplicationName: nil)
        expectEqual(plain?.text, "周会纪要")
        expectEqual(plain?.didRedact, false)
    }
    #endif

    private static func panelBackdropSettingsDefaultAndPersistenceRoundTrip() throws {
        let defaults = PanelBackdropSettings.default
        expectFalse(defaults.enabled)
        expectEqual(defaults.imageFileName, nil)
        expectFalse(defaults.hasImage)
        expectFalse(defaults.isActive)
        expectEqual(defaults.imageRevision, 0)
        expectEqual(defaults.imageIntensity, 0.45)
        expectEqual(defaults.verticalPosition, 0.5)
        expectEqual(defaults.blurRadius, 0.0)

        let clamped = PanelBackdropSettings(
            enabled: true,
            imageFileName: "  source.png  ",
            imageRevision: -4,
            imageIntensity: 3.5,
            verticalPosition: -0.2,
            blurRadius: 99
        )
        expectEqual(clamped.imageFileName, "source.png")
        expectTrue(clamped.hasImage)
        expectTrue(clamped.isActive)
        expectEqual(clamped.imageRevision, 0)
        expectEqual(clamped.imageIntensity, 1.0)
        expectEqual(clamped.verticalPosition, 0.0)
        expectEqual(clamped.blurRadius, 20.0)

        let nanSafe = PanelBackdropSettings(
            enabled: false,
            imageFileName: "   ",
            imageIntensity: .nan,
            verticalPosition: .infinity,
            blurRadius: -.infinity
        )
        expectEqual(nanSafe.imageFileName, nil)
        expectEqual(nanSafe.imageIntensity, 0.45)
        expectEqual(nanSafe.verticalPosition, 0.5)
        expectEqual(nanSafe.blurRadius, 0.0)

        var configured = AppSettings()
        configured.panelBackdrop = PanelBackdropSettings(
            enabled: true,
            imageFileName: "source.webp",
            imageRevision: 3,
            imageIntensity: 0.65,
            verticalPosition: 0.25,
            blurRadius: 6.0
        )
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: configured))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectEqual(decoded.domainSettings.panelBackdrop, configured.panelBackdrop)

        // Legacy payload without `panelBackdrop` must decode cleanly to `.default`.
        var jsonObject = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        jsonObject.removeValue(forKey: "panelBackdrop")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyData)
        expectEqual(decodedLegacy.domainSettings.panelBackdrop, .default)

        let sameChange = AppSettingsChange(previous: configured, next: configured)
        expectFalse(sameChange.panelBackdropChanged)

        var updated = configured
        updated.panelBackdrop.verticalPosition = 0.8
        let diffChange = AppSettingsChange(previous: configured, next: updated)
        expectTrue(diffChange.panelBackdropChanged)
        expectFalse(diffChange.themeChanged)
    }

    private static func panelBackdropCropRectAndScrimCalculations() {
        // 16:9 image cropped into wide horizontal panel (4.5:1) pans vertically by verticalPosition.
        let topCrop = PanelBackdropPolicy.aspectFillCropRect(
            sourceWidth: 1920,
            sourceHeight: 1080,
            targetWidth: 1440,
            targetHeight: 320,
            verticalPosition: 0.0
        )
        let midCrop = PanelBackdropPolicy.aspectFillCropRect(
            sourceWidth: 1920,
            sourceHeight: 1080,
            targetWidth: 1440,
            targetHeight: 320,
            verticalPosition: 0.5
        )
        let bottomCrop = PanelBackdropPolicy.aspectFillCropRect(
            sourceWidth: 1920,
            sourceHeight: 1080,
            targetWidth: 1440,
            targetHeight: 320,
            verticalPosition: 1.0
        )
        let expectedHeight = 1920.0 / (1440.0 / 320.0)
        expectEqual(topCrop.x, 0.0)
        expectEqual(topCrop.y, 0.0)
        expectEqual(topCrop.width, 1920.0)
        expectTrue(abs(topCrop.height - expectedHeight) < 0.001)
        expectTrue(abs(midCrop.y - (1080.0 - expectedHeight) * 0.5) < 0.001)
        expectTrue(abs(bottomCrop.y - (1080.0 - expectedHeight)) < 0.001)

        // Ultra-wide panorama cropped into narrower panel centers horizontally.
        let panoCrop = PanelBackdropPolicy.aspectFillCropRect(
            sourceWidth: 4000,
            sourceHeight: 400,
            targetWidth: 1000,
            targetHeight: 200,
            verticalPosition: 0.9
        )
        expectEqual(panoCrop.x, 1000.0)
        expectEqual(panoCrop.y, 0.0)
        expectEqual(panoCrop.width, 2000.0)
        expectEqual(panoCrop.height, 400.0)

        // Scrim opacity decreases monotonically with intensity and locks to 1.0 when Reduce Transparency is on.
        for isDark in [false, true] {
            let low = PanelBackdropPolicy.scrimOpacity(intensity: 0.0, isDark: isDark)
            let mid = PanelBackdropPolicy.scrimOpacity(intensity: 0.5, isDark: isDark)
            let high = PanelBackdropPolicy.scrimOpacity(intensity: 1.0, isDark: isDark)
            expectTrue(low > mid && mid > high)
            expectTrue(high >= 0.40)
            expectEqual(
                PanelBackdropPolicy.scrimOpacity(intensity: 1.0, isDark: isDark, reduceTransparency: true),
                1.0
            )
            expectEqual(
                PanelBackdropPolicy.cardBarPanelScrimOpacity(intensity: 1.0, isDark: isDark, reduceTransparency: true),
                1.0
            )
            expectEqual(
                PanelBackdropPolicy.cardBarCardScrimOpacity(intensity: 1.0, isDark: isDark, reduceTransparency: true),
                1.0
            )
        }

        // Cache key ignores intensity (applied live in SwiftUI) and invalidates on revision/size/crop/blur.
        let base = PanelBackdropSettings(
            enabled: true,
            imageFileName: "source.png",
            imageRevision: 1,
            imageIntensity: 0.3,
            verticalPosition: 0.5,
            blurRadius: 0
        )
        var intensityChanged = base
        intensityChanged.imageIntensity = 0.9
        expectEqual(
            PanelBackdropCacheKey(settings: base, pixelWidth: 2880, pixelHeight: 640),
            PanelBackdropCacheKey(settings: intensityChanged, pixelWidth: 2880, pixelHeight: 640)
        )

        var revisionChanged = base
        revisionChanged.imageRevision = 2
        expectTrue(
            PanelBackdropCacheKey(settings: base, pixelWidth: 2880, pixelHeight: 640)
                != PanelBackdropCacheKey(settings: revisionChanged, pixelWidth: 2880, pixelHeight: 640)
        )

        var blurChanged = base
        blurChanged.blurRadius = 4.0
        expectTrue(
            PanelBackdropCacheKey(settings: base, pixelWidth: 2880, pixelHeight: 640)
                != PanelBackdropCacheKey(settings: blurChanged, pixelWidth: 2880, pixelHeight: 640)
        )

        expectEqual(PanelBackdropPolicy.sanitizedSourceFileName(forExtension: "JPG"), "source.jpg")
        expectEqual(PanelBackdropPolicy.sanitizedSourceFileName(forExtension: "../heic?"), "source.heic")
        expectEqual(PanelBackdropPolicy.sanitizedSourceFileName(forExtension: ""), "source.png")
    }

    private static func screenshotElementSnapDelayCodecAndClamp() throws {
        // Default (0 ms instant) and clamping on init.
        expectEqual(ScreenshotStyle.default.elementSnapDelayMilliseconds, 0)
        expectEqual(ScreenshotStyle.elementSnapDelayRange, 0...1000)
        expectEqual(ScreenshotStyle.clampedElementSnapDelayMilliseconds(-20), 0)
        expectEqual(ScreenshotStyle.clampedElementSnapDelayMilliseconds(0), 0)
        expectEqual(ScreenshotStyle.clampedElementSnapDelayMilliseconds(2000), 1000)
        expectEqual(ScreenshotStyle.clampedElementSnapDelayMilliseconds(260), 260)
        expectEqual(ScreenshotStyle(elementSnapDelayMilliseconds: -10).elementSnapDelayMilliseconds, 0)
        expectEqual(ScreenshotStyle(elementSnapDelayMilliseconds: 10).elementSnapDelayMilliseconds, 10)
        expectEqual(ScreenshotStyle(elementSnapDelayMilliseconds: 5000).elementSnapDelayMilliseconds, 1000)

        // Missing field decodes to default 0.
        let legacyJSON = Data("{\"cornerRadius\":12}".utf8)
        let legacyDecoded = try JSONDecoder().decode(ScreenshotStyle.self, from: legacyJSON)
        expectEqual(legacyDecoded.elementSnapDelayMilliseconds, 0)

        // Round-trip encode/decode preserves custom value (including 0 and dwell delays).
        let custom = ScreenshotStyle(elementSnapDelayMilliseconds: 320)
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(ScreenshotStyle.self, from: encoded)
        expectEqual(decoded.elementSnapDelayMilliseconds, 320)

        // Double fallback and clamping during decode.
        let doubleJSON = Data("{\"elementSnapDelayMilliseconds\":260.4}".utf8)
        let doubleDecoded = try JSONDecoder().decode(ScreenshotStyle.self, from: doubleJSON)
        expectEqual(doubleDecoded.elementSnapDelayMilliseconds, 260)

        let outOfRangeJSON = Data("{\"elementSnapDelayMilliseconds\":9999}".utf8)
        let clampedDecoded = try JSONDecoder().decode(ScreenshotStyle.self, from: outOfRangeJSON)
        expectEqual(clampedDecoded.elementSnapDelayMilliseconds, 1000)
    }

    private static func screenshotHoverPolicyResolveAndCornerRadius() {
        let screen = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        let window = ScreenshotRect(x: 100, y: 100, width: 800, height: 600)
        let element = ScreenshotRect(x: 200, y: 200, width: 120, height: 40)
        let invalid = ScreenshotRect(x: 0, y: 0, width: 2, height: 2)

        expectEqual(
            ScreenshotHoverPolicy.resolve(element: element, window: window, screenBounds: screen),
            ScreenshotHoverTarget(rect: element, kind: .element)
        )
        expectEqual(
            ScreenshotHoverPolicy.resolve(element: invalid, window: window, screenBounds: screen),
            ScreenshotHoverTarget(rect: window, kind: .window)
        )
        expectEqual(
            ScreenshotHoverPolicy.resolve(element: nil, window: nil, screenBounds: screen),
            ScreenshotHoverTarget(rect: screen, kind: .fullScreen)
        )
        expectNil(
            ScreenshotHoverPolicy.resolve(element: nil, window: nil, screenBounds: invalid)
        )

        expectEqual(ScreenshotHoverPolicy.cornerRadius(for: .element), 2)
        expectEqual(ScreenshotHoverPolicy.cornerRadius(for: .window), 0)
        expectEqual(ScreenshotHoverPolicy.cornerRadius(for: .fullScreen), 0)
    }

    private static func screenshotSnapMorphSpringContinuityAndReduceMotion() {
        let targetA = ScreenshotHoverTarget(
            rect: ScreenshotRect(x: 100, y: 100, width: 200, height: 100),
            kind: .element
        )
        let targetB = ScreenshotHoverTarget(
            rect: ScreenshotRect(x: 500, y: 300, width: 600, height: 400),
            kind: .window
        )
        let targetC = ScreenshotHoverTarget(
            rect: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            kind: .fullScreen
        )

        // First target snaps immediately.
        var morph = ScreenshotSnapMorph()
        expectNil(morph.evaluate(at: 0))
        morph.setTarget(targetA, at: 10.0, reduceMotion: false)
        let first = morph.evaluate(at: 10.0)!
        expectEqual(first.rect, targetA.rect)
        expectEqual(first.cornerRadius, 2)
        expectTrue(first.settled)

        // Tightened spring tuning.
        expectEqual(ScreenshotSnapMorph.response, 0.11)
        expectEqual(ScreenshotSnapMorph.maximumSettleDuration, 0.22)

        // Smooth interpolation to targetB.
        morph.setTarget(targetB, at: 10.5, reduceMotion: false)
        let mid = morph.evaluate(at: 10.5 + 0.04)!
        expectFalse(mid.settled)
        expectTrue(mid.rect.x > targetA.rect.x && mid.rect.x < targetB.rect.x)
        expectTrue(mid.rect.width > targetA.rect.width && mid.rect.width < targetB.rect.width)
        expectTrue(mid.cornerRadius > 0 && mid.cornerRadius < 2)

        // Mid-flight retarget continuity: position at exact retarget time has zero jump.
        let retargetTime = 10.5 + 0.04
        let beforeRetarget = morph.evaluate(at: retargetTime)!
        morph.setTarget(targetC, at: retargetTime, reduceMotion: false)
        let afterRetarget = morph.evaluate(at: retargetTime)!
        expectTrue(abs(afterRetarget.rect.x - beforeRetarget.rect.x) < 1e-6)
        expectTrue(abs(afterRetarget.rect.y - beforeRetarget.rect.y) < 1e-6)
        expectTrue(abs(afterRetarget.rect.width - beforeRetarget.rect.width) < 1e-6)
        expectTrue(abs(afterRetarget.rect.height - beforeRetarget.rect.height) < 1e-6)
        expectTrue(abs(afterRetarget.cornerRadius - beforeRetarget.cornerRadius) < 1e-6)

        // Settles by maximumSettleDuration.
        let settled = morph.evaluate(at: retargetTime + ScreenshotSnapMorph.maximumSettleDuration)!
        expectTrue(settled.settled)
        expectEqual(settled.rect, targetC.rect)
        expectEqual(settled.cornerRadius, 0)

        // Reduce motion snaps immediately.
        morph.setTarget(targetA, at: 20.0, reduceMotion: true)
        let reduced = morph.evaluate(at: 20.0)!
        expectTrue(reduced.settled)
        expectEqual(reduced.rect, targetA.rect)
        expectEqual(reduced.cornerRadius, 2)

        // Reset clears active state.
        morph.reset()
        expectNil(morph.evaluate(at: 21.0))
    }

    private static func screenshotSnapHierarchyBuildDedupAndStep() {
        let screen = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        let window = ScreenshotRect(x: 100, y: 100, width: 800, height: 600)
        let button = ScreenshotRect(x: 200, y: 200, width: 120, height: 40)
        let buttonWrapper = ScreenshotRect(x: 199, y: 199, width: 122, height: 42) // near-identical wrapper
        let panel = ScreenshotRect(x: 150, y: 150, width: 400, height: 300)
        let nearWindow = ScreenshotRect(x: 101, y: 101, width: 798, height: 598) // >=94% of window

        var hierarchy = ScreenshotSnapHierarchy.build(
            candidates: [
                .init(rect: panel, role: "AXGroup"),
                .init(rect: buttonWrapper, role: "AXGroup"),
                .init(rect: button, role: "AXButton"),
                .init(rect: nearWindow, role: "AXWebArea")
            ],
            preferredRect: button,
            windowRect: window,
            screenBounds: screen
        )

        // Deduplicated: button (preferred over wrapper), panel, window (beats nearWindow), fullScreen.
        expectEqual(hierarchy.count, 4)
        expectEqual(hierarchy.levels.map(\.kind), [.element, .element, .window, .fullScreen])
        expectEqual(hierarchy.levels[0].rect, button)
        expectEqual(hierarchy.levels[1].rect, panel)
        expectEqual(hierarchy.levels[2].rect, window)
        expectEqual(hierarchy.levels[3].rect, screen)
        expectEqual(hierarchy.selectedIndex, 0)
        expectEqual(hierarchy.current?.rect, button)

        // Areas are strictly ascending.
        for i in 1..<hierarchy.levels.count {
            expectTrue(hierarchy.levels[i - 1].rect.area < hierarchy.levels[i].rect.area)
        }

        // Scroll up (+1) expands to panel -> window -> fullScreen, clamping at top without wrap.
        expectTrue(hierarchy.step(by: 1))
        expectEqual(hierarchy.current?.rect, panel)
        expectTrue(hierarchy.step(by: 1))
        expectEqual(hierarchy.current?.kind, .window)
        expectTrue(hierarchy.step(by: 1))
        expectEqual(hierarchy.current?.kind, .fullScreen)
        expectFalse(hierarchy.step(by: 1))
        expectEqual(hierarchy.selectedIndex, 3)

        // Scroll down (-2) shrinks back to panel, then clamps at 0 without wrap.
        expectTrue(hierarchy.step(by: -2))
        expectEqual(hierarchy.current?.rect, panel)
        expectTrue(hierarchy.step(by: -5))
        expectEqual(hierarchy.selectedIndex, 0)
        expectFalse(hierarchy.step(by: -1))

        // Maximized window deduplicates into fullScreen (fullScreen wins).
        let maximized = ScreenshotSnapHierarchy.build(
            candidates: [.init(rect: button, role: "AXButton")],
            preferredRect: nil,
            windowRect: ScreenshotRect(x: 0, y: 0, width: 1440, height: 898),
            screenBounds: screen
        )
        expectEqual(maximized.count, 2)
        expectEqual(maximized.levels.map(\.kind), [.element, .fullScreen])
        expectEqual(maximized.current?.kind, .fullScreen)
    }

    private static func screenshotSnapScrollAccumulatorDetentsAndTrackpad() {
        var acc = ScreenshotSnapScrollAccumulator()

        // Discrete mouse wheel: physical UP -> +1, physical DOWN -> -1.
        expectEqual(acc.consume(deltaY: 1, isDirectionInverted: false, isPrecise: false, isMomentum: false, now: 1.0), 1)
        expectEqual(acc.consume(deltaY: -1, isDirectionInverted: false, isPrecise: false, isMomentum: false, now: 1.1), -1)

        // Natural scrolling ON flips deltaY so fingers UP (negative deltaY) still gives +1.
        expectEqual(acc.consume(deltaY: -1, isDirectionInverted: true, isPrecise: false, isMomentum: false, now: 1.2), 1)
        expectEqual(acc.consume(deltaY: 1, isDirectionInverted: true, isPrecise: false, isMomentum: false, now: 1.3), -1)

        // Momentum is ignored.
        expectEqual(acc.consume(deltaY: 100, isDirectionInverted: false, isPrecise: true, isMomentum: true, now: 1.4), 0)

        // Trackpad precise accumulation (threshold = 24pt).
        acc.reset()
        expectEqual(acc.consume(deltaY: 12, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.0), 0)
        expectEqual(acc.consume(deltaY: 12, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.05), 1)

        // Idle gap > 0.25s resets partial accumulation.
        expectEqual(acc.consume(deltaY: 18, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.1), 0)
        expectEqual(acc.consume(deltaY: 10, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.5), 0)

        // Direction reversal resets partial accumulation.
        expectEqual(acc.consume(deltaY: -12, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.55), 0)
        expectEqual(acc.consume(deltaY: -12, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 2.60), -1)

        // Clamped to at most 2 steps per event.
        expectEqual(acc.consume(deltaY: 200, isDirectionInverted: false, isPrecise: true, isMomentum: false, now: 3.0), 2)
    }

    private static func exportDirectoryPathRoundTripAndLegacyDecode() throws {
        expectEqual(AppSettings().exportDirectoryPath, "")

        var configured = AppSettings()
        configured.exportDirectoryPath = "/tmp/PastePlusExports"
        configured.screenRecordSettings.outputDirectoryPath = "/tmp/PastePlusRecordings"
        configured.screenRecordSettings.askOutputPathEveryTime = false

        let encoded = try JSONEncoder().encode(PersistentSettings(settings: configured))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectEqual(decoded.domainSettings.exportDirectoryPath, "/tmp/PastePlusExports")
        expectEqual(decoded.domainSettings.screenRecordSettings.outputDirectoryPath, "/tmp/PastePlusRecordings")
        expectFalse(decoded.domainSettings.screenRecordSettings.askOutputPathEveryTime)

        // Legacy payload missing `exportDirectoryPath` must decode cleanly to "".
        var jsonObject = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        jsonObject.removeValue(forKey: "exportDirectoryPath")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyData)
        expectEqual(decodedLegacy.domainSettings.exportDirectoryPath, "")
        expectEqual(decodedLegacy.domainSettings.screenRecordSettings.outputDirectoryPath, "/tmp/PastePlusRecordings")

        // SQLite settings round-trip preserves `exportDirectoryPath`.
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-export-settings-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }
        let store = SQLiteDatabaseStore(databaseURL: tempDir.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }
        try store.saveSettings(configured)
        let loaded = try store.loadSettings()
        expectEqual(loaded.exportDirectoryPath, "/tmp/PastePlusExports")
        expectEqual(loaded.screenRecordSettings.outputDirectoryPath, "/tmp/PastePlusRecordings")
    }

    private static func exportDirectoryResolutionAndFallback() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-export-fallback-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let fallback = root.appendingPathComponent("FallbackDownloads", isDirectory: true)
        let custom = root.appendingPathComponent("Custom/Nested", isDirectory: true)

        // Blank / whitespace resolves to fallback and creates it.
        let resolvedBlank = ClipboardRecordExport.resolvedDirectory(
            configuredPath: "   ",
            fallbackDirectory: fallback
        )
        expectEqual(resolvedBlank.standardizedFileURL, fallback.standardizedFileURL)
        expectTrue(fileManager.fileExists(atPath: fallback.path))

        // Valid missing custom directory is created and returned.
        let resolvedCustom = ClipboardRecordExport.resolvedDirectory(
            configuredPath: custom.path,
            fallbackDirectory: fallback
        )
        expectEqual(resolvedCustom.standardizedFileURL, custom.standardizedFileURL)
        expectTrue(fileManager.fileExists(atPath: custom.path))

        // Path blocked by a regular file falls back gracefully.
        let blocked = root.appendingPathComponent("not-a-directory")
        try Data("blocker".utf8).write(to: blocked)
        let resolvedBlocked = ClipboardRecordExport.resolvedDirectory(
            configuredPath: blocked.path,
            fallbackDirectory: fallback
        )
        expectEqual(resolvedBlocked.standardizedFileURL, fallback.standardizedFileURL)

        // Save with valid custom path writes into custom directory; blocked path falls back.
        let record = ClipboardRecord.fixture(kind: .text, preview: "hello", text: "hello world", createdAt: .constant)
        let savedCustom = try ClipboardRecordExport.save(
            record,
            configuredPath: custom.path,
            fallbackDirectory: fallback
        )
        expectEqual(savedCustom.deletingLastPathComponent().standardizedFileURL, custom.standardizedFileURL)
        expectEqual(try String(contentsOf: savedCustom, encoding: .utf8), "hello world")

        let savedFallback = try ClipboardRecordExport.save(
            record,
            configuredPath: blocked.path,
            fallbackDirectory: fallback
        )
        expectEqual(savedFallback.deletingLastPathComponent().standardizedFileURL, fallback.standardizedFileURL)
        expectEqual(try String(contentsOf: savedFallback, encoding: .utf8), "hello world")

        // Unlinked PNG data export avoids overwrite and falls back when custom path is blocked.
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let firstPNG = try ClipboardRecordExport.saveImageData(
            pngBytes,
            pathExtension: "png",
            baseName: "pin-shot",
            configuredPath: custom.path,
            fallbackDirectory: fallback
        )
        let secondPNG = try ClipboardRecordExport.saveImageData(
            pngBytes,
            pathExtension: "png",
            baseName: "pin-shot",
            configuredPath: custom.path,
            fallbackDirectory: fallback
        )
        expectEqual(firstPNG.lastPathComponent, "pin-shot.png")
        expectEqual(secondPNG.lastPathComponent, "pin-shot-1.png")
        expectEqual(try Data(contentsOf: secondPNG), pngBytes)

        let fallbackPNG = try ClipboardRecordExport.saveImageData(
            pngBytes,
            pathExtension: "png",
            baseName: "pin-shot",
            configuredPath: blocked.path,
            fallbackDirectory: fallback
        )
        expectEqual(fallbackPNG.deletingLastPathComponent().standardizedFileURL, fallback.standardizedFileURL)
        expectEqual(try Data(contentsOf: fallbackPNG), pngBytes)
    }

    private static func directSaveDirectoryResolutionRequiresConfiguredWritablePath() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-direct-save-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        // 1. Empty or whitespace-only paths return nil (no implicit Downloads fallback).
        expectNil(ClipboardRecordExport.resolvedConfiguredDirectory(configuredPath: ""))
        expectNil(ClipboardRecordExport.resolvedConfiguredDirectory(configuredPath: "   \n"))
        expectNil(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: nil,
                exportDirectoryPath: ""
            )
        )
        expectNil(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: "   ",
                exportDirectoryPath: "  \t "
            )
        )

        // 2. Valid nested configured export directory is created and returned.
        let exportDir = root.appendingPathComponent("Exports/Screenshots", isDirectory: true)
        let resolvedExport = ClipboardRecordExport.resolvedConfiguredDirectory(configuredPath: exportDir.path)
        expectEqual(resolvedExport?.standardizedFileURL, exportDir.standardizedFileURL)
        expectTrue(fileManager.fileExists(atPath: exportDir.path))
        expectEqual(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: nil,
                exportDirectoryPath: exportDir.path
            )?.standardizedFileURL,
            exportDir.standardizedFileURL
        )

        // 3. Configured path blocked by a regular file returns nil rather than falling back to Downloads.
        let blocked = root.appendingPathComponent("blocked-path")
        try Data("not-a-dir".utf8).write(to: blocked)
        expectNil(ClipboardRecordExport.resolvedConfiguredDirectory(configuredPath: blocked.path))
        expectNil(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: nil,
                exportDirectoryPath: blocked.path
            )
        )

        // 4. Preset save directory takes precedence over exportDirectoryPath when valid;
        //    falls back to valid exportDirectoryPath when blank/blocked; returns nil when both invalid.
        let presetDir = root.appendingPathComponent("PresetShots", isDirectory: true)
        expectEqual(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: presetDir.path,
                exportDirectoryPath: exportDir.path
            )?.standardizedFileURL,
            presetDir.standardizedFileURL
        )
        expectEqual(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: "   ",
                exportDirectoryPath: exportDir.path
            )?.standardizedFileURL,
            exportDir.standardizedFileURL
        )
        expectEqual(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: blocked.path,
                exportDirectoryPath: exportDir.path
            )?.standardizedFileURL,
            exportDir.standardizedFileURL
        )
        expectNil(
            ClipboardRecordExport.resolvedDirectSaveDirectory(
                presetSaveDirectoryPath: blocked.path,
                exportDirectoryPath: blocked.path
            )
        )

        // 5. Saving twice to the resolved direct directory avoids overwriting existing files.
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let targetDir = ClipboardRecordExport.resolvedDirectSaveDirectory(
            presetSaveDirectoryPath: nil,
            exportDirectoryPath: exportDir.path
        )!
        let first = try ClipboardRecordExport.saveImageData(
            pngBytes,
            pathExtension: "png",
            baseName: "PastePlus-20261217-120000",
            to: targetDir
        )
        let second = try ClipboardRecordExport.saveImageData(
            pngBytes,
            pathExtension: "png",
            baseName: "PastePlus-20261217-120000",
            to: targetDir
        )
        expectEqual(first.lastPathComponent, "PastePlus-20261217-120000.png")
        expectEqual(second.lastPathComponent, "PastePlus-20261217-120000-1.png")
        expectEqual(try Data(contentsOf: first), pngBytes)
        expectEqual(try Data(contentsOf: second), pngBytes)
    }

    private static func sqliteUpsertCanonicalIDOnDedupAndFetchById() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-dedup-pk-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let store = SQLiteDatabaseStore(databaseURL: root.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }

        let limits = ClipboardHistoryLimits.default
        let favDate = Date.constant.addingTimeInterval(30)
        let original = ClipboardRecord.fixture(
            kind: .text,
            preview: "pinned text",
            text: "pinned text",
            contentHash: "hash-same-content",
            createdAt: .constant,
            favoritedAt: favDate
        )
        let firstResult = try store.upsertRecordReturningResult(original, limits: limits)
        expectEqual(firstResult.record.id, original.id)
        expectEqual(firstResult.persistedRecord?.id, original.id)

        let group = ClipboardGroup(name: "Refs", colorIndex: 2)
        try store.createGroup(group, recordIDs: [original.id])

        // Upsert duplicate with different UUID: canonical ID must reuse `original.id` and keep favorite + group.
        let duplicate = ClipboardRecord.fixture(
            id: UUID(),
            kind: .text,
            preview: "pinned text",
            text: "pinned text",
            contentHash: "hash-same-content",
            createdAt: Date.constant.addingTimeInterval(120)
        )
        expectTrue(duplicate.id != original.id)
        let dedupResult = try store.upsertRecordReturningResult(duplicate, limits: limits)
        expectEqual(dedupResult.record.id, original.id)
        expectEqual(dedupResult.persistedRecord?.id, original.id)
        expectEqual(dedupResult.persistedRecord?.favoritedAt, favDate)

        // Primary-key lookup finds canonical record, not transient duplicate ID, and returns nil after delete.
        let fetched = try store.fetchRecord(id: original.id)
        expectEqual(fetched?.id, original.id)
        expectEqual(fetched?.favoritedAt, favDate)
        expectNil(try store.fetchRecord(id: duplicate.id))
        expectNil(try store.fetchRecord(id: UUID()))

        let memberships = try store.fetchGroupMembershipIndex()
        expectEqual(memberships[original.id], [group.id])

        try store.deleteRecord(id: original.id)
        expectNil(try store.fetchRecord(id: original.id))

        // JSON fallback budget helper also returns canonical committedRecord on dedup.
        var inMemory: [ClipboardRecord] = [original]
        let budgetResult = ClipboardHistoryBudget.upsert(duplicate, in: &inMemory, limits: limits)
        expectTrue(budgetResult.isDuplicate)
        expectEqual(budgetResult.committedRecord.id, original.id)
        expectEqual(budgetResult.committedRecord.favoritedAt, favDate)
    }

    private static func markdownExportDirectoryPathRoundTripAndLegacyDecode() throws {
        expectEqual(AppSettings().markdownExportDirectoryPath, "")

        var configured = AppSettings()
        configured.markdownExportDirectoryPath = "/tmp/PastePlusMarkdownExports"
        configured.exportDirectoryPath = "/tmp/PastePlusExports"

        let encoded = try JSONEncoder().encode(PersistentSettings(settings: configured))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectEqual(decoded.domainSettings.markdownExportDirectoryPath, "/tmp/PastePlusMarkdownExports")
        expectEqual(decoded.domainSettings.exportDirectoryPath, "/tmp/PastePlusExports")

        // Legacy payload missing `markdownExportDirectoryPath` must decode cleanly to "".
        var jsonObject = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        jsonObject.removeValue(forKey: "markdownExportDirectoryPath")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyData)
        expectEqual(decodedLegacy.domainSettings.markdownExportDirectoryPath, "")
        expectEqual(decodedLegacy.domainSettings.exportDirectoryPath, "/tmp/PastePlusExports")

        // SQLite settings round-trip preserves `markdownExportDirectoryPath`.
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-md-export-settings-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }
        let store = SQLiteDatabaseStore(databaseURL: tempDir.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }
        try store.saveSettings(configured)
        let loaded = try store.loadSettings()
        expectEqual(loaded.markdownExportDirectoryPath, "/tmp/PastePlusMarkdownExports")
        expectEqual(loaded.exportDirectoryPath, "/tmp/PastePlusExports")
    }

    private static func sqliteFetchAllGroupMembersReturnsMoreThan200InPanelOrder() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-group-all-members-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let store = SQLiteDatabaseStore(databaseURL: root.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }

        let limits = ClipboardHistoryLimits(retentionDays: 0, maximumRecordCount: 500)
        let group = ClipboardGroup(name: "Large Collection", colorIndex: 1, createdAt: .constant, updatedAt: .constant)
        try store.createGroup(group, recordIDs: [])

        var inserted: [(id: UUID, addedAt: Date)] = []
        inserted.reserveCapacity(205)

        for i in 0..<205 {
            let record = ClipboardRecord.fixture(
                id: UUID(),
                kind: .text,
                preview: "Item \(i)",
                text: "Item \(i)",
                contentHash: "hash-large-\(i)",
                createdAt: Date.constant.addingTimeInterval(Double(i))
            )
            _ = try store.upsertRecord(record, limits: limits)
            // Share an identical timestamp for indices 10 and 11 to also verify `r.id DESC` tie-breaker.
            let addedAt = Date.constant.addingTimeInterval(Double(i == 11 ? 10 : i))
            try store.setGroupMembership(recordIDs: [record.id], groupID: group.id, isMember: true, date: addedAt)
            inserted.append((id: record.id, addedAt: addedAt))
        }

        let expectedOrder = inserted.sorted { lhs, rhs in
            if lhs.addedAt != rhs.addedAt {
                return lhs.addedAt > rhs.addedAt
            }
            return lhs.id.uuidString > rhs.id.uuidString
        }.map(\.id)

        let limited = try store.fetchGroupMembers(groupID: group.id, limit: 200)
        expectEqual(limited.count, 200)
        expectEqual(limited.map(\.id), Array(expectedOrder.prefix(200)))

        let all = try store.fetchAllGroupMembers(groupID: group.id)
        expectEqual(all.count, 205)
        expectEqual(all.map(\.id), expectedOrder)
    }

    private static func collectionMarkdownExportProducesFolderWithOrderAndImages() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-md-export-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let sourcesDir = root.appendingPathComponent("sources", isDirectory: true)
        try fileManager.createDirectory(at: sourcesDir, withIntermediateDirectories: true)

        // Create minimal PNG, JPG, and TIFF source files via ImageIO, plus a `.pasteboard` sidecar next to the TIFF.
        let pngURL = sourcesDir.appendingPathComponent("sample.png")
        let jpgURL = sourcesDir.appendingPathComponent("photo.jpg")
        let tiffURL = sourcesDir.appendingPathComponent("clip.tiff")
        let sidecarURL = sourcesDir.appendingPathComponent("clip.tiff.pasteboard")
        try makeMinimalTestImage(at: pngURL, type: .png)
        try makeMinimalTestImage(at: jpgURL, type: .jpeg)
        try makeMinimalTestImage(at: tiffURL, type: .tiff)
        try Data("sidecar".utf8).write(to: sidecarURL)

        let missingImageURL = sourcesDir.appendingPathComponent("does-not-exist.png")

        let records: [ClipboardRecord] = [
            ClipboardRecord.fixture(
                kind: .text,
                preview: "First line",
                text: "\nFirst line\nSecond line\n",
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .link,
                preview: "https://example.com/docs",
                text: "https://example.com/docs",
                urlString: "https://example.com/docs",
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .link,
                preview: "See https://example.com/guide for details",
                text: "See https://example.com/guide for details",
                urlString: "https://example.com/guide",
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .image,
                preview: "[PNG]",
                imagePath: pngURL.path,
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .image,
                preview: "[JPG]",
                imagePath: jpgURL.path,
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .image,
                preview: "[TIFF]",
                imagePath: tiffURL.path,
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .image,
                preview: "[Missing]",
                imagePath: missingImageURL.path,
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .image,
                preview: "[Duplicate PNG]",
                imagePath: pngURL.path,
                createdAt: .constant
            ),
            ClipboardRecord.fixture(
                kind: .file,
                preview: "two files",
                text: "/Users/test/notes.md\n/Users/test/with`backtick.txt",
                createdAt: .constant
            )
        ]

        let outputDir = root.appendingPathComponent("exports", isDirectory: true)
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)

        let first = try ClipboardCollectionMarkdownExport.export(
            collectionName: "Reading / Notes",
            records: records,
            to: outputDir,
            now: fixedNow
        )

        expectEqual(first.recordCount, 9)
        expectEqual(first.exportedImageCount, 3)
        expectEqual(first.missingImageCount, 1)
        expectFalse(first.usedFallbackDirectory)
        expectEqual(first.markdownFileURL.lastPathComponent, "Reading - Notes.md")
        guard let imagesDir = first.imagesDirectoryURL else {
            fatalError("Expected non-nil imagesDirectoryURL")
        }
        expectTrue(fileManager.fileExists(atPath: imagesDir.path))

        let markdown = try String(contentsOf: first.markdownFileURL, encoding: .utf8)
        let expectedMarkdown = [
            "First line\nSecond line",
            "<https://example.com/docs>",
            "See https://example.com/guide for details",
            "![](images/001.png)",
            "![](images/002.jpg)",
            "![](images/003.png)",
            "> [\(L("图片文件已缺失", "Missing image file"))]",
            "![](images/001.png)",
            "- `/Users/test/notes.md`\n- ``/Users/test/with`backtick.txt``"
        ].joined(separator: "\n\n") + "\n"
        expectEqual(markdown, expectedMarkdown)

        // Verify images directory contents: exactly 001.png, 002.jpg, 003.png (no .pasteboard, no duplicate 004).
        let imageFiles = try fileManager.contentsOfDirectory(atPath: imagesDir.path).sorted()
        expectEqual(imageFiles, ["001.png", "002.jpg", "003.png"])

        // Verify PNG & JPG copied verbatim, TIFF converted to PNG with PNG magic bytes.
        expectEqual(try Data(contentsOf: imagesDir.appendingPathComponent("001.png")), try Data(contentsOf: pngURL))
        expectEqual(try Data(contentsOf: imagesDir.appendingPathComponent("002.jpg")), try Data(contentsOf: jpgURL))
        let convertedPNGData = try Data(contentsOf: imagesDir.appendingPathComponent("003.png"))
        expectTrue(convertedPNGData.count >= 8)
        expectEqual(Array(convertedPNGData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        // Repeated export with identical `now` creates `-1` folder without overwriting first.
        let second = try ClipboardCollectionMarkdownExport.export(
            collectionName: "Reading / Notes",
            records: records,
            to: outputDir,
            now: fixedNow
        )
        expectEqual(second.directoryURL.lastPathComponent, first.directoryURL.lastPathComponent + "-1")
        expectTrue(fileManager.fileExists(atPath: first.markdownFileURL.path))
        expectTrue(fileManager.fileExists(atPath: second.markdownFileURL.path))

        // Text-only collection creates no `images/` directory.
        let textOnlyDir = root.appendingPathComponent("text-only", isDirectory: true)
        let textOnlyResult = try ClipboardCollectionMarkdownExport.export(
            collectionName: "Pure Text",
            records: [ClipboardRecord.fixture(kind: .text, preview: "hello", text: "hello", createdAt: .constant)],
            to: textOnlyDir,
            now: fixedNow
        )
        expectNil(textOnlyResult.imagesDirectoryURL)
        expectEqual(textOnlyResult.exportedImageCount, 0)
        expectFalse(fileManager.fileExists(atPath: textOnlyResult.directoryURL.appendingPathComponent("images").path))

        // Empty collection throws `.emptyCollection` and creates no folder.
        let emptyDir = root.appendingPathComponent("empty-export", isDirectory: true)
        do {
            _ = try ClipboardCollectionMarkdownExport.export(
                collectionName: "Empty",
                records: [],
                to: emptyDir,
                now: fixedNow
            )
            fatalError("Expected CollectionMarkdownExportError.emptyCollection")
        } catch let error as CollectionMarkdownExportError {
            expectEqual(error, .emptyCollection)
        }
        expectFalse(fileManager.fileExists(atPath: emptyDir.path))

        // sanitizeName cleans forbidden characters, Windows reserved names, long names, and blank names.
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName("a/b:c*?\"<>|"), "a-b-c")
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName("   \n\t  "), L("收藏夹", "Collection"))
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName("CON"), "_CON")
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName("nul"), "_nul")
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName("COM1"), "_COM1")
        let longCJK = String(repeating: "剪", count: 80)
        expectEqual(ClipboardCollectionMarkdownExport.sanitizeName(longCJK).count, 64)

        // File-occupied configuredPath falls back to fallbackDirectory with `usedFallbackDirectory == true`.
        let blockedFile = root.appendingPathComponent("blocked-path")
        try Data("file".utf8).write(to: blockedFile)
        let fallbackDir = root.appendingPathComponent("fallback-downloads", isDirectory: true)
        let fallbackResult = try ClipboardCollectionMarkdownExport.export(
            collectionName: "Fallback",
            records: [ClipboardRecord.fixture(kind: .text, preview: "ok", text: "ok", createdAt: .constant)],
            configuredPath: blockedFile.path,
            fallbackDirectory: fallbackDir,
            now: fixedNow
        )
        expectTrue(fallbackResult.usedFallbackDirectory)
        expectEqual(
            fallbackResult.directoryURL.deletingLastPathComponent().standardizedFileURL,
            fallbackDir.standardizedFileURL
        )

        // Cancellation throws CancellationError and leaves zero `.tmp` or output directories in parentDirectory.
        let cancelDir = root.appendingPathComponent("cancel-export", isDirectory: true)
        try fileManager.createDirectory(at: cancelDir, withIntermediateDirectories: true)
        var checks = 0
        do {
            _ = try ClipboardCollectionMarkdownExport.export(
                collectionName: "Cancelled",
                records: [
                    ClipboardRecord.fixture(kind: .image, preview: "[PNG]", imagePath: pngURL.path, createdAt: .constant),
                    ClipboardRecord.fixture(kind: .text, preview: "later", text: "later", createdAt: .constant)
                ],
                to: cancelDir,
                now: fixedNow,
                isCancelled: {
                    checks += 1
                    // Allow initial guard and first record, cancel on second record after staging/images were created.
                    return checks >= 3
                }
            )
            fatalError("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
        let leftover = try fileManager.contentsOfDirectory(atPath: cancelDir.path)
        expectEqual(leftover, [])
    }

    private static func makeMinimalTestImage(at url: URL, type: UTType) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 2 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("Failed to create CGContext")
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let cgImage = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else {
            fatalError("Failed to create CGImageDestination for \(type.identifier)")
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            fatalError("Failed to finalize test image at \(url.path)")
        }
    }

    private static func soundFeedbackSettingsDefaultsCodableAndPersistence() throws {
        // Defaults and clamping
        let defaults = SoundFeedbackSettings.default
        expectFalse(defaults.isEnabled)
        expectEqual(defaults.volume, 0.5)
        expectEqual(defaults.choice(for: .clipboardCopy), .system(name: "Tink"))
        expectEqual(defaults.choice(for: .clipboardPaste), .system(name: "Pop"))
        expectEqual(defaults.choice(for: .screenshotComplete), .coreAudioSystem(fileName: "Screen Capture.aif"))
        expectEqual(defaults.choice(for: .recordingStart), .coreAudioSystem(fileName: "begin_record.caf"))
        expectEqual(defaults.choice(for: .recordingStop), .coreAudioSystem(fileName: "end_record.caf"))

        var unclampedLow = defaults
        unclampedLow.volume = -0.3
        expectEqual(unclampedLow.clamped().volume, 0.0)

        var unclampedHigh = defaults
        unclampedHigh.volume = 1.8
        expectEqual(unclampedHigh.clamped().volume, 1.0)

        var unclampedNaN = defaults
        unclampedNaN.volume = .nan
        expectEqual(unclampedNaN.clamped().volume, 0.5)

        // SoundChoice JSON round-trip & unknown kind fallback to .none
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let choices: [SoundChoice] = [
            .none,
            .system(name: "Pop"),
            .coreAudioSystem(fileName: "Shutter.aif"),
            .userSound(fileName: "custom.wav")
        ]
        for choice in choices {
            let data = try encoder.encode(choice)
            let decoded = try decoder.decode(SoundChoice.self, from: data)
            expectEqual(decoded, choice)
        }
        let unknownKindJSON = Data(#"{"kind":"futureSynth","value":"laser"}"#.utf8)
        expectEqual(try decoder.decode(SoundChoice.self, from: unknownKindJSON), .none)

        // SoundFeedbackSettings encodes eventSounds as JSON object & backfills missing keys / ignores unknown keys
        var custom = SoundFeedbackSettings(isEnabled: true, volume: 0.75)
        custom.setChoice(.none, for: .clipboardCopy)
        custom.setChoice(.userSound(fileName: "ding.caf"), for: .clipboardPaste)
        custom.setChoice(.coreAudioSystem(fileName: "Shutter.aif"), for: .screenshotComplete)
        let encodedSettings = try encoder.encode(custom)
        let rawObject = try JSONSerialization.jsonObject(with: encodedSettings) as? [String: Any]
        expectTrue(rawObject?["eventSounds"] is [String: Any])
        let decodedCustom = try decoder.decode(SoundFeedbackSettings.self, from: encodedSettings)
        expectEqual(decodedCustom, custom)

        let partialJSON = Data("""
        {
            "isEnabled": true,
            "volume": 2.5,
            "eventSounds": {
                "clipboardCopy": {"kind": "system", "value": "Glass"},
                "unknownFutureEvent": {"kind": "system", "value": "Ping"}
            }
        }
        """.utf8)
        let decodedPartial = try decoder.decode(SoundFeedbackSettings.self, from: partialJSON)
        expectTrue(decodedPartial.isEnabled)
        expectEqual(decodedPartial.volume, 1.0)
        expectEqual(decodedPartial.choice(for: .clipboardCopy), .system(name: "Glass"))
        expectEqual(decodedPartial.choice(for: .clipboardPaste), .system(name: "Pop"))
        expectEqual(decodedPartial.choice(for: .screenshotComplete), .coreAudioSystem(fileName: "Screen Capture.aif"))
        expectEqual(decodedPartial.choice(for: .recordingStart), .coreAudioSystem(fileName: "begin_record.caf"))
        expectEqual(decodedPartial.choice(for: .recordingStop), .coreAudioSystem(fileName: "end_record.caf"))

        // PersistentSettings backward compatibility when `soundFeedback` is absent
        let legacyData = try encoder.encode(PersistentSettings())
        var legacyDict = try JSONSerialization.jsonObject(with: legacyData) as? [String: Any] ?? [:]
        legacyDict.removeValue(forKey: "soundFeedback")
        let strippedLegacyData = try JSONSerialization.data(withJSONObject: legacyDict)
        let decodedLegacy = try decoder.decode(PersistentSettings.self, from: strippedLegacyData)
        expectEqual(decodedLegacy.soundFeedback, .default)
        expectEqual(decodedLegacy.domainSettings.soundFeedback, .default)

        // PersistentSettings round-trip with customized soundFeedback
        var appSettings = AppSettings()
        appSettings.soundFeedback = custom
        let persistedData = try encoder.encode(PersistentSettings(settings: appSettings))
        let decodedPersisted = try decoder.decode(PersistentSettings.self, from: persistedData)
        expectEqual(decodedPersisted.domainSettings.soundFeedback, custom)
    }

    private static func syncSettingsPersistence() throws {
        var settings = AppSettings()
        expectEqual(settings.sync, SyncSettings(isEnabled: true, sendsClipboard: true, receivesClipboard: true, automaticLimitMB: 50))
        let previous = settings
        settings.sync = SyncSettings(isEnabled: false, sendsClipboard: false, receivesClipboard: true, automaticLimitMB: 200)
        expectTrue(AppSettingsChange(previous: previous, next: settings).syncChanged)
        expectFalse(AppSettingsChange(previous: settings, next: settings).syncChanged)

        let data = try JSONEncoder().encode(PersistentSettings(settings: settings))
        expectEqual(try JSONDecoder().decode(PersistentSettings.self, from: data).domainSettings.sync, settings.sync)

        // 旧版本没有这一项；个别字段缺失、写坏时只影响它自己。
        var stored = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for (value, expected) in [
            (nil, SyncSettings.default),
            ("坏的", .default),
            (["sendsClipboard": false], SyncSettings(sendsClipboard: false)),
            (["isEnabled": "也许", "automaticLimitMB": -5], SyncSettings(automaticLimitMB: 1)),
        ] as [(Any?, SyncSettings)] {
            stored["sync"] = value
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: JSONSerialization.data(withJSONObject: stored))
            expectEqual(decoded.domainSettings.sync, expected)
        }
    }

    private static func soundFeedbackFallbackResolutionCooldownAndChangeDetection() {
        // CoreAudio whitelist fallback resolution
        expectEqual(
            SoundFeedbackResolution.fallbackChoice(for: .coreAudioSystem(fileName: "Screen Capture.aif"), event: .screenshotComplete),
            .system(name: "Glass")
        )
        expectEqual(
            SoundFeedbackResolution.fallbackChoice(for: .coreAudioSystem(fileName: "Shutter.aif"), event: .screenshotComplete),
            .system(name: "Glass")
        )
        expectEqual(
            SoundFeedbackResolution.fallbackChoice(for: .coreAudioSystem(fileName: "begin_record.caf"), event: .recordingStart),
            .system(name: "Tink")
        )
        expectEqual(
            SoundFeedbackResolution.fallbackChoice(for: .coreAudioSystem(fileName: "end_record.caf"), event: .recordingStop),
            .system(name: "Morse")
        )
        expectEqual(SoundFeedbackResolution.fallbackChoice(for: .none, event: .clipboardCopy), nil)
        expectEqual(SoundFeedbackResolution.fallbackChoice(for: .system(name: "Tink"), event: .clipboardCopy), nil)
        expectEqual(SoundFeedbackResolution.fallbackChoice(for: .userSound(fileName: "a.wav"), event: .clipboardCopy), nil)

        // Cooldown (250ms copy, 150ms others), cross-event non-blocking, and recording suppression
        var tracker = SoundFeedbackCooldownTracker()
        expectTrue(tracker.shouldPlay(event: .clipboardCopy, now: 10.0, isRecordingSuppressed: false))
        expectFalse(tracker.shouldPlay(event: .clipboardCopy, now: 10.24, isRecordingSuppressed: false))
        expectTrue(tracker.shouldPlay(event: .clipboardPaste, now: 10.05, isRecordingSuppressed: false))
        expectFalse(tracker.shouldPlay(event: .clipboardPaste, now: 10.19, isRecordingSuppressed: false))
        expectTrue(tracker.shouldPlay(event: .clipboardPaste, now: 10.21, isRecordingSuppressed: false))
        expectTrue(tracker.shouldPlay(event: .clipboardCopy, now: 10.25, isRecordingSuppressed: false))

        // Recording suppression mutes copy/paste/screenshot, allows recordingStart/recordingStop
        expectFalse(tracker.shouldPlay(event: .clipboardCopy, now: 20.0, isRecordingSuppressed: true))
        expectFalse(tracker.shouldPlay(event: .clipboardPaste, now: 20.0, isRecordingSuppressed: true))
        expectFalse(tracker.shouldPlay(event: .screenshotComplete, now: 20.0, isRecordingSuppressed: true))
        expectTrue(tracker.shouldPlay(event: .recordingStart, now: 20.0, isRecordingSuppressed: true))
        expectTrue(tracker.shouldPlay(event: .recordingStop, now: 20.0, isRecordingSuppressed: true))
        // Suppressed events must not have consumed their cooldown slot
        expectTrue(tracker.shouldPlay(event: .screenshotComplete, now: 20.01, isRecordingSuppressed: false))

        // AppSettingsChange.soundFeedbackChanged
        let base = AppSettings()
        expectFalse(AppSettingsChange(previous: base, next: base).soundFeedbackChanged)

        var toggled = base
        toggled.soundFeedback.isEnabled = true
        expectTrue(AppSettingsChange(previous: base, next: toggled).soundFeedbackChanged)

        var recolored = base
        recolored.soundFeedback.setChoice(.system(name: "Hero"), for: .clipboardPaste)
        expectTrue(AppSettingsChange(previous: base, next: recolored).soundFeedbackChanged)
    }
}

extension PastePlusCoreBehaviorTests {
    static func historyTabSettingsNormalizeReorderAndNavigate() throws {
        // Default settings and HistoryFilter metadata.
        let defaults = HistoryTabSettings.default
        expectEqual(defaults.order, HistoryFilter.allCases)
        expectEqual(defaults.hidden, [])
        expectEqual(defaults.visibleTabs, HistoryFilter.allCases)
        expectTrue(defaults.containsTodos)
        expectEqual(defaults.defaultTab, .all)
        expectEqual(defaults.defaultReturnTab, .all)
        expectEqual(HistoryFilter.allCases.map(\.systemImage), [
            "doc.on.clipboard", "star", "text.alignleft", "link", "photo", "checklist", "qrcode"
        ])
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(HistoryFilter.allCases.map(\.title), ["All", "Favorites", "Text", "Links", "Images", "Todos", "QR"])
            expectEqual(HistoryFilter.allCases.map(\.subtitle), [
                "All clipboard items",
                "Starred items & collections",
                "Plain text items",
                "URLs & links",
                "Images & screenshots",
                "Todo items",
                "Generated QR codes"
            ])
        }
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(HistoryFilter.allCases.map(\.title), ["全部", "收藏", "文本", "链接", "图片", "待办", "二维码"])
            expectEqual(HistoryFilter.allCases.map(\.subtitle), [
                "所有剪贴板记录",
                "星标记录与收藏夹",
                "纯文本记录",
                "网址与链接",
                "图片与截图",
                "待办事项",
                "已生成的二维码"
            ])
        }

        // ANSI keyCode 1..7 mapping (5 is 23, 6 is 22).
        expectEqual(HistoryFilter.fromShortcutKeyCode(18), 1)
        expectEqual(HistoryFilter.fromShortcutKeyCode(19), 2)
        expectEqual(HistoryFilter.fromShortcutKeyCode(20), 3)
        expectEqual(HistoryFilter.fromShortcutKeyCode(21), 4)
        expectEqual(HistoryFilter.fromShortcutKeyCode(23), 5)
        expectEqual(HistoryFilter.fromShortcutKeyCode(22), 6)
        expectEqual(HistoryFilter.fromShortcutKeyCode(26), 7)
        expectEqual(HistoryFilter.fromShortcutKeyCode(24), nil)
        expectEqual(HistoryFilter.fromShortcutKeyCode(0), nil)

        // Dedupe, append missing tabs in default order, sort hidden by order.
        let deduped = HistoryTabSettings(
            order: [.qrCodes, .text, .qrCodes, .favorites],
            hidden: [.image, .text, .image]
        )
        expectEqual(deduped.order, [.qrCodes, .text, .favorites, .all, .link, .image, .todos])
        expectEqual(deduped.hidden, [.text, .image])
        expectEqual(deduped.visibleTabs, [.qrCodes, .favorites, .all, .link, .todos])
        expectEqual(deduped.defaultTab, .qrCodes)
        expectEqual(deduped.defaultReturnTab, .all)

        // Unknown JSON raw values are dropped silently and normalized.
        let unknownJSON = Data(#"{"order":["unknown","link","link","todos"],"hidden":["bogus","all","link"]}"#.utf8)
        let decodedUnknown = try JSONDecoder().decode(HistoryTabSettings.self, from: unknownJSON)
        expectEqual(decodedUnknown.order, [.link, .todos, .all, .favorites, .text, .image, .qrCodes])
        expectEqual(decodedUnknown.hidden, [.link, .all])
        expectEqual(decodedUnknown.defaultTab, .todos)
        expectEqual(decodedUnknown.defaultReturnTab, .todos)

        // All-hidden JSON keeps order[0] visible.
        let allHiddenJSON = Data(#"{"order":["image","text"],"hidden":["all","favorites","text","link","image","todos","qrCodes"]}"#.utf8)
        let decodedAllHidden = try JSONDecoder().decode(HistoryTabSettings.self, from: allHiddenJSON)
        expectEqual(decodedAllHidden.visibleTabs, [.image])
        expectFalse(decodedAllHidden.canHide(.image))
        expectEqual(decodedAllHidden.settingVisible(.image, false), decodedAllHidden)

        // Last-visible-tab protection via settingVisible.
        var single = HistoryTabSettings.default
        for tab in [HistoryFilter.all, .favorites, .text, .link, .image, .qrCodes] {
            expectTrue(single.canHide(tab))
            single = single.settingVisible(tab, false)
        }
        expectEqual(single.visibleTabs, [.todos])
        expectFalse(single.canHide(.todos))
        expectEqual(single.settingVisible(.todos, false), single)

        // Reorder preserves hidden state, and re-enabling restores the reordered position.
        let hiddenThenMoved = HistoryTabSettings.default
            .settingVisible(.link, false)
            .moving(.link, toOrderIndex: 1)
        expectEqual(hiddenThenMoved.order[1], .link)
        expectFalse(hiddenThenMoved.isVisible(.link))
        let movedByOffset = hiddenThenMoved.moving(.link, by: 1)
        expectEqual(movedByOffset.order[2], .link)
        expectFalse(movedByOffset.isVisible(.link))
        let reenabled = movedByOffset.settingVisible(.link, true)
        expectEqual(reenabled.visibleTabs[2], .link)

        // Navigation helpers: resolvedTab, advancedTab, tab(atShortcutNumber:).
        let nav = HistoryTabSettings(
            order: [.favorites, .text, .link, .all, .image, .todos, .qrCodes],
            hidden: [.text, .all, .todos]
        )
        expectEqual(nav.visibleTabs, [.favorites, .link, .image, .qrCodes])
        expectEqual(nav.resolvedTab(for: nil), .favorites)
        expectEqual(nav.resolvedTab(for: .image), .image)
        expectEqual(nav.resolvedTab(for: .text), .favorites)

        expectEqual(nav.advancedTab(from: .favorites, by: 1), .link)
        expectEqual(nav.advancedTab(from: .qrCodes, by: 1), .favorites)
        expectEqual(nav.advancedTab(from: .favorites, by: -1), .qrCodes)
        expectEqual(nav.advancedTab(from: .link, by: -2), .qrCodes)
        expectEqual(nav.advancedTab(from: .text, by: 1), .favorites)
        expectEqual(nav.advancedTab(from: .text, by: 0), .favorites)
        expectEqual(nav.advancedTab(from: .text, by: -1), .qrCodes)

        expectEqual(nav.tab(atShortcutNumber: 0), nil)
        expectEqual(nav.tab(atShortcutNumber: 1), .favorites)
        expectEqual(nav.tab(atShortcutNumber: 2), .link)
        expectEqual(nav.tab(atShortcutNumber: 4), .qrCodes)
        expectEqual(nav.tab(atShortcutNumber: 5), nil)
    }

    static func historyTabSettingsPersistenceAndTodoShortcutRouting() throws {
        // Legacy JSON without new fields decodes to defaults.
        let legacyData = Data("{}".utf8)
        let legacyDecoded = try JSONDecoder().decode(PersistentSettings.self, from: legacyData)
        expectEqual(legacyDecoded.historyTabs, .default)
        expectEqual(legacyDecoded.openTodoInHistoryPanel, false)
        expectEqual(legacyDecoded.lastHistoryTab, nil)

        // Unknown lastHistoryTab value decodes safely to nil.
        let futureLastTabData = Data(#"{"lastHistoryTab":"futureTab","openTodoInHistoryPanel":true}"#.utf8)
        let futureLastTabDecoded = try JSONDecoder().decode(PersistentSettings.self, from: futureLastTabData)
        expectEqual(futureLastTabDecoded.lastHistoryTab, nil)
        expectEqual(futureLastTabDecoded.openTodoInHistoryPanel, true)

        // Round-trip through PersistentSettings <-> AppSettings.
        let customTabs = HistoryTabSettings(
            order: [.todos, .favorites, .all, .text, .link, .image, .qrCodes],
            hidden: [.qrCodes]
        )
        let original = AppSettings(
            historyTabs: customTabs,
            openTodoInHistoryPanel: true,
            lastHistoryTab: .favorites
        )
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: original))
        let roundTripped = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(roundTripped.historyTabs, customTabs)
        expectEqual(roundTripped.openTodoInHistoryPanel, true)
        expectEqual(roundTripped.lastHistoryTab, .favorites)

        // openTodoInHistoryPanel auto-disables when todos tab is hidden, and stays false when re-enabled.
        let initDisabled = AppSettings(
            historyTabs: HistoryTabSettings.default.settingVisible(.todos, false),
            openTodoInHistoryPanel: true
        )
        expectEqual(initDisabled.openTodoInHistoryPanel, false)

        var mutated = AppSettings(openTodoInHistoryPanel: true)
        mutated.historyTabs = mutated.historyTabs.settingVisible(.todos, false)
        mutated.normalizeHistoryTabs()
        expectEqual(mutated.openTodoInHistoryPanel, false)
        mutated.historyTabs = mutated.historyTabs.settingVisible(.todos, true)
        mutated.normalizeHistoryTabs()
        expectEqual(mutated.openTodoInHistoryPanel, false)

        // PersistentSettings also clamps openTodoInHistoryPanel to false if todos is hidden in JSON.
        let conflictingJSON = Data(#"{"historyTabs":{"order":["all"],"hidden":["todos"]},"openTodoInHistoryPanel":true}"#.utf8)
        let decodedConflicting = try JSONDecoder().decode(PersistentSettings.self, from: conflictingJSON)
        expectEqual(decodedConflicting.openTodoInHistoryPanel, false)

        // AppSettingsChange.historyTabsChanged tracks historyTabs and openTodoInHistoryPanel.
        let base = AppSettings()
        var tabsChanged = base
        tabsChanged.historyTabs = base.historyTabs.settingVisible(.qrCodes, false)
        expectTrue(AppSettingsChange(previous: base, next: tabsChanged).historyTabsChanged)

        var routingChanged = base
        routingChanged.openTodoInHistoryPanel = true
        expectTrue(AppSettingsChange(previous: base, next: routingChanged).historyTabsChanged)

        var lastTabOnly = base
        lastTabOnly.lastHistoryTab = .image
        expectFalse(AppSettingsChange(previous: base, next: lastTabOnly).historyTabsChanged)

        // TodoShortcutRoutingPolicy: all 4 branches.
        let withTodos = HistoryTabSettings.default
        let withoutTodos = HistoryTabSettings.default.settingVisible(.todos, false)

        expectEqual(
            TodoShortcutRoutingPolicy.action(
                openTodoInHistoryPanel: false,
                historyTabs: withTodos,
                historyPanelVisible: false,
                currentHistoryTab: .all
            ),
            .toggleStandaloneTodoPanel
        )
        expectEqual(
            TodoShortcutRoutingPolicy.action(
                openTodoInHistoryPanel: true,
                historyTabs: withoutTodos,
                historyPanelVisible: true,
                currentHistoryTab: .all
            ),
            .toggleStandaloneTodoPanel
        )
        expectEqual(
            TodoShortcutRoutingPolicy.action(
                openTodoInHistoryPanel: true,
                historyTabs: withTodos,
                historyPanelVisible: false,
                currentHistoryTab: .todos
            ),
            .showHistoryOnTodos
        )
        expectEqual(
            TodoShortcutRoutingPolicy.action(
                openTodoInHistoryPanel: true,
                historyTabs: withTodos,
                historyPanelVisible: true,
                currentHistoryTab: .all
            ),
            .switchVisibleHistoryToTodos
        )
        expectEqual(
            TodoShortcutRoutingPolicy.action(
                openTodoInHistoryPanel: true,
                historyTabs: withTodos,
                historyPanelVisible: true,
                currentHistoryTab: .todos
            ),
            .hideHistoryPanel
        )
    }

    static func combinedSoundFeedbackAndHistoryTabsPersistence() throws {
        // Legacy JSON missing both soundFeedback and historyTabs fields decodes safely to defaults.
        let legacyJSON = Data(#"{"theme":"dark","autoHidePanels":false}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(PersistentSettings.self, from: legacyJSON)
        let legacyDomain = legacyDecoded.domainSettings
        expectEqual(legacyDomain.soundFeedback, .default)
        expectEqual(legacyDomain.historyTabs, .default)
        expectEqual(legacyDomain.openTodoInHistoryPanel, false)
        expectEqual(legacyDomain.lastHistoryTab, nil)

        // Combined encode/decode round-trip with custom soundFeedback + historyTabs + openTodoInHistoryPanel + lastHistoryTab.
        var customSound = SoundFeedbackSettings(
            isEnabled: true,
            volume: 0.72,
            eventSounds: SoundFeedbackSettings.defaultEventSounds()
        )
        customSound.setChoice(.userSound(fileName: "click.wav"), for: .clipboardCopy)
        customSound.setChoice(.none, for: .clipboardPaste)
        customSound.setChoice(.system(name: "Pop"), for: .screenshotComplete)

        let customTabs = HistoryTabSettings(
            order: [.favorites, .todos, .all, .text, .link, .image, .qrCodes],
            hidden: [.link, .qrCodes]
        )

        let original = AppSettings(
            soundFeedback: customSound,
            historyTabs: customTabs,
            openTodoInHistoryPanel: true,
            lastHistoryTab: .todos
        )

        let encoded = try JSONEncoder().encode(PersistentSettings(settings: original))
        let roundTripped = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(roundTripped.soundFeedback, customSound)
        expectEqual(roundTripped.historyTabs, customTabs)
        expectEqual(roundTripped.openTodoInHistoryPanel, true)
        expectEqual(roundTripped.lastHistoryTab, .todos)

        // AppSettingsChange tracks soundFeedback and historyTabs independently without cross-triggering.
        var soundOnly = original
        soundOnly.soundFeedback.volume = 0.4
        let soundChange = AppSettingsChange(previous: original, next: soundOnly)
        expectTrue(soundChange.soundFeedbackChanged)
        expectFalse(soundChange.historyTabsChanged)

        var tabsOnly = original
        tabsOnly.historyTabs = original.historyTabs.settingVisible(.image, false)
        let tabsChange = AppSettingsChange(previous: original, next: tabsOnly)
        expectFalse(tabsChange.soundFeedbackChanged)
        expectTrue(tabsChange.historyTabsChanged)
    }

    private static func imageExportFormatDecodingAndPersistence() throws {
        expectEqual(AppSettings().imageExportFormat, .png)

        let cases: [(String, ImageExportFormat)] = [
            (#"{"imageExportFormat":"png"}"#, .png),
            (#"{"imageExportFormat":"jpeg"}"#, .jpeg),
            (#"{"imageExportFormat":"jpg"}"#, .jpeg),
            (#"{"imageExportFormat":"JPG"}"#, .jpeg),
            (#"{"imageExportFormat":"heic"}"#, .heic),
            (#"{"imageExportFormat":"webp"}"#, .png),
            (#"{}"#, .png)
        ]
        for (json, expected) in cases {
            let decoded = try JSONDecoder().decode(PersistentSettings.self, from: Data(json.utf8))
            expectEqual(decoded.domainSettings.imageExportFormat, expected)
        }

        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-image-format-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let store = SQLiteDatabaseStore(databaseURL: tempDir.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }

        var configured = AppSettings()
        configured.imageExportFormat = .heic
        try store.saveSettings(configured)
        let loaded = try store.loadSettings()
        expectEqual(loaded.imageExportFormat, .heic)
    }

    private static func nativeImageExportEncoderAndRecordExport() throws {
        let width = 32
        let height = 32
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            expectTrue(false, "Failed to create RGBA CGContext")
            return
        }
        // Transparent background (alpha=0, rgb=0), opaque blue center square.
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 8, y: 8, width: 16, height: 16))
        guard let alphaImage = context.makeImage() else {
            expectTrue(false, "Failed to create CGImage")
            return
        }

        // PNG preserves alpha and has valid PNG signature.
        guard let pngData = ImageExportEncoder.encode(alphaImage, format: .png) else {
            expectTrue(false, "PNG encode should succeed")
            return
        }
        expectEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        if let decodedPNG = CGImageSourceCreateWithData(pngData as CFData, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
            let cornerAlpha = sampleRGBA(decodedPNG, x: 1, y: 1)?.a ?? 255
            expectEqual(cornerAlpha, 0, "PNG export should keep transparent corners")
        } else {
            expectTrue(false, "Decoded PNG should be valid")
        }

        // JPEG composites alpha onto white background and has valid JPEG header.
        guard let jpegData = ImageExportEncoder.encode(alphaImage, format: .jpeg) else {
            expectTrue(false, "JPEG encode should succeed")
            return
        }
        expectEqual(Array(jpegData.prefix(3)), [0xFF, 0xD8, 0xFF])
        if let decodedJPEG = CGImageSourceCreateWithData(jpegData as CFData, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
            let corner = sampleRGBA(decodedJPEG, x: 1, y: 1)
            expectTrue((corner?.r ?? 0) >= 248 && (corner?.g ?? 0) >= 248 && (corner?.b ?? 0) >= 248, "JPEG transparent corners must composite onto white")
            expectEqual(corner?.a ?? 0, 255)
            let center = sampleRGBA(decodedJPEG, x: 16, y: 16)
            expectTrue((center?.b ?? 0) >= 220 && (center?.r ?? 255) <= 30, "JPEG center pixel should stay blue")
        } else {
            expectTrue(false, "Decoded JPEG should be valid")
        }

        // HEIC produces valid HEIC container.
        guard let heicData = ImageExportEncoder.encode(alphaImage, format: .heic) else {
            expectTrue(false, "HEIC encode should succeed")
            return
        }
        if let heicSource = CGImageSourceCreateWithData(heicData as CFData, nil),
           let decodedHEIC = CGImageSourceCreateImageAtIndex(heicSource, 0, nil) {
            expectEqual(CGImageSourceGetType(heicSource) as String?, UTType.heic.identifier)
            expectEqual(decodedHEIC.width, width)
            expectEqual(decodedHEIC.height, height)
        } else {
            expectTrue(false, "Decoded HEIC should be valid")
        }

        // ClipboardRecordExport: copy directly when format matches (.jpg -> .jpeg), transcode when format differs (.png -> .jpeg/.heic).
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("PastePlus-export-transcode-\(UUID().uuidString)")
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let downloads = tempDir.appendingPathComponent("Downloads", isDirectory: true)
        let jpgSource = tempDir.appendingPathComponent("photo.jpg")
        let sentinelJPG = jpegData + Data([0xAA, 0xBB, 0xCC])
        try sentinelJPG.write(to: jpgSource)
        let jpgRecord = ClipboardRecord.fixture(kind: .image, preview: "jpg", imagePath: jpgSource.path, createdAt: .constant)
        let directJPGExport = try ClipboardRecordExport.save(jpgRecord, to: downloads, imageFormat: .jpeg)
        expectEqual(directJPGExport.pathExtension, "jpg")
        expectEqual(try Data(contentsOf: directJPGExport), sentinelJPG, "Matching .jpg export to .jpeg should copy directly without re-encoding")

        let pngSource = tempDir.appendingPathComponent("transparent.png")
        try pngData.write(to: pngSource)
        let pngRecord = ClipboardRecord.fixture(kind: .image, preview: "png", imagePath: pngSource.path, createdAt: .constant)

        let transcodedJPG = try ClipboardRecordExport.save(pngRecord, to: downloads, imageFormat: .jpeg)
        expectEqual(transcodedJPG.pathExtension, "jpeg")
        expectEqual(Array((try Data(contentsOf: transcodedJPG)).prefix(3)), [0xFF, 0xD8, 0xFF])

        let transcodedHEIC = try ClipboardRecordExport.save(pngRecord, to: downloads, imageFormat: .heic)
        expectEqual(transcodedHEIC.pathExtension, "heic")
        if let heicSource = CGImageSourceCreateWithURL(transcodedHEIC as CFURL, nil) {
            expectEqual(CGImageSourceGetType(heicSource) as String?, UTType.heic.identifier)
        } else {
            expectTrue(false, "Exported HEIC file should be readable by ImageIO")
        }

        // singleImageFileURL & isImageExportable
        let txtFile = tempDir.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: txtFile)
        let subDir = tempDir.appendingPathComponent("subdir", isDirectory: true)
        try fileManager.createDirectory(at: subDir, withIntermediateDirectories: true)

        let singleImageFileRecord = ClipboardRecord.fixture(kind: .file, preview: pngSource.lastPathComponent, text: pngSource.path, createdAt: .constant)
        let singleTxtFileRecord = ClipboardRecord.fixture(kind: .file, preview: txtFile.lastPathComponent, text: txtFile.path, createdAt: .constant)
        let multiFileRecord = ClipboardRecord.fixture(kind: .file, preview: "2 items", text: "\(pngSource.path)\n\(jpgSource.path)", createdAt: .constant)
        let missingFileRecord = ClipboardRecord.fixture(kind: .file, preview: "missing.png", text: tempDir.appendingPathComponent("missing.png").path, createdAt: .constant)
        let dirFileRecord = ClipboardRecord.fixture(kind: .file, preview: "subdir", text: subDir.path, createdAt: .constant)

        expectEqual(ClipboardRecordExport.singleImageFileURL(for: singleImageFileRecord)?.path, pngSource.path)
        expectEqual(ClipboardRecordExport.singleImageFileURL(for: singleTxtFileRecord), nil)
        expectEqual(ClipboardRecordExport.singleImageFileURL(for: multiFileRecord), nil)
        expectEqual(ClipboardRecordExport.singleImageFileURL(for: missingFileRecord), nil)
        expectEqual(ClipboardRecordExport.singleImageFileURL(for: dirFileRecord), nil)
        expectTrue(ClipboardRecordExport.isImageExportable(pngRecord))
        expectTrue(ClipboardRecordExport.isImageExportable(singleImageFileRecord))
        expectTrue(!ClipboardRecordExport.isImageExportable(singleTxtFileRecord))
        expectTrue(!ClipboardRecordExport.isImageExportable(multiFileRecord))

        // ClipboardRecordExport.save on single-image .file exports image (copy when matching, transcode otherwise)
        let savedFilePNG = try ClipboardRecordExport.save(singleImageFileRecord, to: downloads, imageFormat: .png)
        expectEqual(savedFilePNG.pathExtension, "png")
        expectEqual(try Data(contentsOf: savedFilePNG), pngData)
        let savedFileJPG = try ClipboardRecordExport.save(singleImageFileRecord, to: downloads, imageFormat: .jpeg)
        expectEqual(savedFileJPG.pathExtension, "jpeg")
        expectEqual(Array((try Data(contentsOf: savedFileJPG)).prefix(3)), [0xFF, 0xD8, 0xFF])
        let savedTxtFallback = try ClipboardRecordExport.save(singleTxtFileRecord, to: downloads, imageFormat: .png)
        expectEqual(savedTxtFallback.pathExtension, "txt")

        // ClipboardRecordExport.export writes directly to destination and overwrites existing target
        let customSaveAsImage = tempDir.appendingPathComponent("custom/save-as.png")
        try Data("stale".utf8).write(to: tempDir.appendingPathComponent("existing.png"))
        try ClipboardRecordExport.export(pngRecord, to: customSaveAsImage, imageFormat: .png)
        expectEqual(try Data(contentsOf: customSaveAsImage), pngData)

        let overwriteTarget = tempDir.appendingPathComponent("existing.png")
        try ClipboardRecordExport.export(singleImageFileRecord, to: overwriteTarget, imageFormat: .jpeg)
        expectEqual(Array((try Data(contentsOf: overwriteTarget)).prefix(3)), [0xFF, 0xD8, 0xFF])

        let customSaveAsText = tempDir.appendingPathComponent("custom/save-as.txt")
        let textRecord = ClipboardRecord.fixture(kind: .text, preview: "save-as-body", text: "save-as-body", createdAt: .constant)
        try ClipboardRecordExport.export(textRecord, to: customSaveAsText, imageFormat: .png)
        expectEqual(String(data: try Data(contentsOf: customSaveAsText), encoding: .utf8), "save-as-body")
    }

    private static func sampleRGBA(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    private static func settingsGuidanceReconciliationAutoDismissAndPersistence() throws {
        // 1. Fresh install immunity: Quick Start visible, all catalog features pre-seen, no update banner.
        var fresh = SettingsGuidance()
        fresh.reconcileOnLaunch(currentVersion: "0.21.1", hasExistingSettings: false)
        expectFalse(fresh.quickStartDismissed)
        expectEqual(fresh.lastSeenAppVersion, "0.21.1")
        expectEqual(fresh.dismissedUpdateBannerVersion, "0.21.1")
        expectEqual(Set(fresh.seenFeatureIDs), Set(FeatureBadgeCatalog.allIDs))
        expectFalse(fresh.shouldShowUpdateBanner(currentVersion: "0.21.1"))
        for section in SettingsGuidanceSection.allCases {
            expectFalse(fresh.hasUnseenFeatures(in: section))
        }
        fresh.dismissQuickStart()
        expectTrue(fresh.quickStartDismissed)
        expectFalse(fresh.shouldShowUpdateBanner(currentVersion: "0.21.1"))

        // 2. Existing user upgrading with missing settingsGuidance in persisted JSON.
        let legacyJSON = Data(#"{"theme":"ink"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyJSON)
        expectEqual(decodedLegacy.schemaVersion, 1)
        expectFalse(decodedLegacy.hasPersistedSettingsGuidance)
        var upgradeFromLegacy = decodedLegacy.domainSettings.settingsGuidance
        upgradeFromLegacy.reconcileOnLaunch(currentVersion: "0.21.1", hasExistingSettings: true)
        expectTrue(upgradeFromLegacy.quickStartDismissed)
        expectEqual(upgradeFromLegacy.dismissedUpdateBannerVersion, "")
        expectEqual(upgradeFromLegacy.lastSeenAppVersion, "0.21.1")
        expectTrue(upgradeFromLegacy.shouldShowUpdateBanner(currentVersion: "0.21.1"))
        expectFalse(upgradeFromLegacy.shouldShowUpdateBanner(currentVersion: ""))
        // 0.21.0 badges are pre-marked seen; 0.21.1 badges remain unseen.
        expectFalse(upgradeFromLegacy.isFeatureUnseen(FeatureBadgeCatalog.historyTabs))
        expectFalse(upgradeFromLegacy.isFeatureUnseen(FeatureBadgeCatalog.soundFeedback))
        expectFalse(upgradeFromLegacy.isFeatureUnseen(FeatureBadgeCatalog.screenshotPanelShortcuts))
        expectTrue(upgradeFromLegacy.isFeatureUnseen(FeatureBadgeCatalog.imageExportFormat))
        expectTrue(upgradeFromLegacy.isFeatureUnseen(FeatureBadgeCatalog.recordingUnlimitedMP4))
        expectTrue(upgradeFromLegacy.hasUnseenFeatures(in: .general, isAdvanced: false))
        expectFalse(upgradeFromLegacy.hasUnseenFeatures(in: .general, isAdvanced: true))
        expectFalse(upgradeFromLegacy.hasUnseenFeatures(in: .panels), "history_tabs was pre-marked seen")
        expectTrue(upgradeFromLegacy.hasUnseenFeatures(in: .recording, isAdvanced: false))
        expectFalse(upgradeFromLegacy.hasUnseenFeatures(in: .shortcuts))

        // 3. Existing user with settingsGuidance where lastSeenAppVersion != currentVersion.
        var versionUpgrade = SettingsGuidance(
            quickStartDismissed: false,
            lastSeenAppVersion: "0.21.0",
            dismissedUpdateBannerVersion: "0.21.0",
            seenFeatureIDs: [FeatureBadgeCatalog.soundFeedback]
        )
        versionUpgrade.reconcileOnLaunch(currentVersion: "0.21.1", hasExistingSettings: true)
        expectFalse(versionUpgrade.quickStartDismissed)
        expectEqual(versionUpgrade.lastSeenAppVersion, "0.21.1")
        expectFalse(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.soundFeedback))
        expectTrue(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.historyTabs))
        expectTrue(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.imageExportFormat))
        expectTrue(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.recordingUnlimitedMP4))

        // 4. Auto-dismiss ("看过即消") basic vs advanced and update banner dismissal.
        // Badges follow the page that hosts the setting: image format in General, tab order in Panels.
        expectTrue(versionUpgrade.markSectionSeen(.general, includeBasic: true, includeAdvanced: false))
        expectFalse(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.imageExportFormat))
        expectFalse(versionUpgrade.hasUnseenFeatures(in: .general))
        expectTrue(versionUpgrade.isFeatureUnseen(FeatureBadgeCatalog.historyTabs))
        expectTrue(versionUpgrade.hasUnseenFeatures(in: .panels, isAdvanced: false))
        expectTrue(versionUpgrade.markSectionSeen(.panels, includeBasic: true, includeAdvanced: false))
        expectFalse(versionUpgrade.hasUnseenFeatures(in: .panels))

        // Advanced badges stay until the drawer has been opened.
        expectTrue(versionUpgrade.hasUnseenFeatures(in: .shortcuts, isAdvanced: true))
        expectFalse(versionUpgrade.markSectionSeen(.shortcuts, includeBasic: true, includeAdvanced: false))
        expectTrue(versionUpgrade.markSectionSeen(.shortcuts, includeBasic: true, includeAdvanced: true))
        expectFalse(versionUpgrade.hasUnseenFeatures(in: .shortcuts))

        expectTrue(upgradeFromLegacy.markSectionSeen(.recording, includeBasic: true, includeAdvanced: false))
        expectFalse(upgradeFromLegacy.hasUnseenFeatures(in: .recording))
        upgradeFromLegacy.dismissUpdateBanner(version: "0.21.1")
        expectFalse(upgradeFromLegacy.shouldShowUpdateBanner(currentVersion: "0.21.1"))
        expectTrue(upgradeFromLegacy.shouldShowUpdateBanner(currentVersion: "0.21.2"))

        // 5. JSON round-trip (including "settingsGuidance" key) and SQLite persistence.
        var customSettings = AppSettings()
        customSettings.settingsGuidance = SettingsGuidance(
            quickStartDismissed: true,
            lastSeenAppVersion: "0.21.1",
            dismissedUpdateBannerVersion: "0.21.1",
            seenFeatureIDs: [FeatureBadgeCatalog.imageExportFormat, FeatureBadgeCatalog.recordingUnlimitedMP4]
        )
        let encodedData = try JSONEncoder().encode(PersistentSettings(settings: customSettings))
        let jsonObject = try JSONSerialization.jsonObject(with: encodedData) as? [String: Any]
        expectTrue(jsonObject?["settingsGuidance"] != nil, "PersistentSettings must encode under settingsGuidance key")
        let decodedCustom = try JSONDecoder().decode(PersistentSettings.self, from: encodedData)
        expectTrue(decodedCustom.hasPersistedSettingsGuidance)
        expectEqual(decodedCustom.schemaVersion, 1)
        expectEqual(decodedCustom.domainSettings.settingsGuidance, customSettings.settingsGuidance)

        let partialGuidanceData = Data(#"{"settingsGuidance":{}}"#.utf8)
        let decodedPartial = try JSONDecoder().decode(PersistentSettings.self, from: partialGuidanceData)
        expectTrue(decodedPartial.hasPersistedSettingsGuidance)
        expectEqual(decodedPartial.domainSettings.settingsGuidance, SettingsGuidance())

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-guidance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SQLiteDatabaseStore(databaseURL: tempDir.appendingPathComponent("db.sqlite3"))
        try store.open()
        defer { store.close() }

        let emptyLoad = try store.load()
        expectFalse(emptyLoad.hasExistingSettings)
        expectFalse(emptyLoad.hasPersistedSettingsGuidance)

        try store.saveSettings(customSettings)
        let populatedLoad = try store.load()
        expectTrue(populatedLoad.hasExistingSettings)
        expectTrue(populatedLoad.hasPersistedSettingsGuidance)
        expectEqual(populatedLoad.settings.settingsGuidance, customSettings.settingsGuidance)

        // 6. AppLinks userGuideURL & changelogURL routing.
        expectEqual(AppLinks.userGuideURL(for: .zhHans).absoluteString, "https://pasteplus.akang.store")
        expectEqual(AppLinks.userGuideURL(for: .en).absoluteString, "https://pasteplus.akang.store/en")
        expectEqual(AppLinks.changelogURL(for: .zhHans).absoluteString, "https://pasteplus.akang.store/changelog")
        expectEqual(AppLinks.changelogURL(for: .en).absoluteString, "https://pasteplus.akang.store/en/changelog")
    }

    private static func screenshotM1LegacyCompatibilityAndQuickPresets() throws {
        // 1. Existing v0.21.2 config JSON decodes identically with safe defaults and schemaVersion = 1.
        let v0212JSON = Data("""
        {
            "schemaVersion": 1,
            "screenshotStyle": {
                "cornerRadius": 12,
                "shadowEnabled": true,
                "contentPadding": 16,
                "lastAnnotationTool": "futureUnknownTool",
                "defaultAnnotationTool": "anotherUnknownTool"
            }
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: v0212JSON)
        expectEqual(decodedLegacy.schemaVersion, 1)
        let legacyDomain = decodedLegacy.domainSettings
        expectEqual(legacyDomain.screenshotStyle.cornerRadius, 12)
        expectEqual(legacyDomain.screenshotStyle.shadowEnabled, true)
        expectEqual(legacyDomain.screenshotStyle.contentPadding, 16)
        expectEqual(legacyDomain.screenshotStyle.postSelectionAction, .annotate)
        expectEqual(legacyDomain.screenshotStyle.highlighterStyle, .freehand)
        expectEqual(legacyDomain.screenshotStyle.highlighterOpacity, ScreenshotStyle.defaultHighlighterOpacity)
        expectEqual(legacyDomain.screenshotStyle.eraserMode, .vector)
        expectEqual(legacyDomain.screenshotStyle.lastAnnotationTool, .rectangle, "Unknown lastAnnotationTool must fall back to .rectangle")
        expectEqual(legacyDomain.screenshotStyle.defaultAnnotationTool, .rectangle, "Unknown defaultAnnotationTool must fall back to .rectangle")
        expectEqual(legacyDomain.screenshotQuickPresets, [])

        // 2. Unknown postSelectionAction / highlighterStyle / eraserMode and out-of-range highlighterOpacity clamp safely.
        let futureStyleJSON = Data("""
        {
            "postSelectionAction": "uploadToSpace",
            "highlighterStyle": "radialGlow",
            "highlighterOpacity": 0.95,
            "eraserMode": "quantum",
            "lastAnnotationTool": "stepStamp",
            "defaultAnnotationTool": "highlighter"
        }
        """.utf8)
        let decodedFutureStyle = try JSONDecoder().decode(ScreenshotStyle.self, from: futureStyleJSON)
        expectEqual(decodedFutureStyle.postSelectionAction, .annotate)
        expectEqual(decodedFutureStyle.highlighterStyle, .freehand)
        expectEqual(decodedFutureStyle.highlighterOpacity, ScreenshotStyle.highlighterOpacityRange.upperBound)
        expectEqual(decodedFutureStyle.eraserMode, .vector)
        expectEqual(decodedFutureStyle.lastAnnotationTool, .stepStamp)
        expectEqual(decodedFutureStyle.defaultAnnotationTool, .highlighter)
        expectEqual(ScreenshotStyle(highlighterOpacity: 0.05).highlighterOpacity, ScreenshotStyle.highlighterOpacityRange.lowerBound)
        expectEqual(ScreenshotStyle(highlighterOpacity: .nan).highlighterOpacity, ScreenshotStyle.defaultHighlighterOpacity)

        // 3. ScreenshotQuickPreset round-trip & AppSettingsChange tracking.
        let hkSave = HotKey(keyCode: 19, modifierFlags: 0x0010_0000 | 0x0008_0000)
        let hkCopy = HotKey(keyCode: 20, modifierFlags: 0x0010_0000 | 0x0008_0000)
        let presetSave = ScreenshotQuickPreset(
            name: "Clean Save",
            action: .save,
            applyStyle: false,
            saveDirectoryPath: "/tmp/pasteplus-shots",
            hotKey: hkSave
        )
        let presetCopy = ScreenshotQuickPreset(
            name: "Styled Copy",
            action: .copy,
            applyStyle: true,
            saveDirectoryPath: "   ",
            hotKey: .unset
        )
        expectNil(presetCopy.saveDirectoryPath)
        expectNil(presetCopy.hotKey)

        var custom = AppSettings()
        custom.screenshotStyle.postSelectionAction = .pin
        custom.screenshotStyle.highlighterStyle = .rectangle
        custom.screenshotStyle.highlighterOpacity = 0.55
        custom.screenshotStyle.eraserMode = .restoreMask
        custom.screenshotQuickPresets = [presetSave, presetCopy]

        let encoded = try JSONEncoder().encode(PersistentSettings(settings: custom))
        let roundTripped = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(roundTripped.screenshotStyle, custom.screenshotStyle)
        expectEqual(roundTripped.screenshotQuickPresets, custom.screenshotQuickPresets)

        let baseline = AppSettings()
        expectTrue(AppSettingsChange(previous: baseline, next: custom).hotKeysChanged)

        // 4. Quick-preset hotkey conflict detection with protected screenshot shortcut and other slots.
        var presetSet = HotKeyAssignmentSet.from(settings: custom)
        let stealScreenshot = HotKeyAssignmentPolicy.assign(
            presetSet.screenshot,
            to: .screenshotQuickPreset(presetCopy.id),
            in: presetSet
        )
        expectTrue(stealScreenshot.rejected)
        expectEqual(stealScreenshot.blockedBy, .screenshot)

        let overrideTodo = HotKeyAssignmentPolicy.assign(
            presetSet.todo,
            to: .screenshotQuickPreset(presetCopy.id),
            in: presetSet
        )
        expectFalse(overrideTodo.rejected)
        expectEqual(overrideTodo.cleared, [.todo])
        expectEqual(overrideTodo.set.hotKey(for: .screenshotQuickPreset(presetCopy.id)), presetSet.todo)
        expectEqual(overrideTodo.set.hotKey(for: .todo), .unset)

        // sanitizeLoaded clears duplicate preset hotkeys while keeping the earlier binding.
        presetSet.screenshotQuickPresets[1].hotKey = hkSave
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(presetSet)
        expectEqual(sanitized.cleared, [.screenshotQuickPreset(presetCopy.id)])
        expectEqual(sanitized.set.hotKey(for: .screenshotQuickPreset(presetSave.id)), hkSave)
        expectEqual(sanitized.set.hotKey(for: .screenshotQuickPreset(presetCopy.id)), .unset)

        // Verify distinct check recognizes preset hotkeys.
        expectTrue(HotKeyConflictPolicy.areDistinct([presetSet.screenshot, hkSave, hkCopy]))
        expectFalse(HotKeyConflictPolicy.areDistinct([presetSet.screenshot, hkSave, hkSave]))
    }

    private static func screenshotM2StepStampEllipseHighlighterAndEraser() throws {
        // 1. Sequence-number capabilities across all annotation kinds.
        expectTrue(ScreenshotAnnotationKind.stepStamp.supportsSequenceNumber)
        expectFalse(ScreenshotAnnotationKind.stepStamp.drawsSequenceBadge)
        expectTrue(ScreenshotAnnotationKind.ellipse.supportsSequenceNumber)
        expectTrue(ScreenshotAnnotationKind.ellipse.drawsSequenceBadge)
        expectFalse(ScreenshotAnnotationKind.highlighter.supportsSequenceNumber)
        expectFalse(ScreenshotAnnotationKind.eraser.supportsSequenceNumber)

        // 2. Step Stamp auto-numbering, move, recolor, hit-testing, and renumber-on-delete.
        let stamp1 = ScreenshotAnnotation(
            kind: .stepStamp,
            startX: 0.2,
            startY: 0.2,
            endX: 0.2,
            endY: 0.2,
            lineWidthNormalized: 0.012,
            color: .red,
            sequenceNumber: 1
        )
        let ellipse2 = ScreenshotAnnotation(
            kind: .ellipse,
            startX: 0.4,
            startY: 0.2,
            endX: 0.8,
            endY: 0.6,
            lineWidthNormalized: 0.012,
            color: .blue,
            sequenceNumber: 2,
            lineStyle: .dashed
        )
        let stamp3 = ScreenshotAnnotation(
            kind: .stepStamp,
            startX: 0.5,
            startY: 0.8,
            endX: 0.5,
            endY: 0.8,
            lineWidthNormalized: 0.012,
            color: .green,
            sequenceNumber: 3
        )
        expectEqual(ScreenshotAnnotationNumbering.nextNumber(in: [stamp1, ellipse2, stamp3]), 4)
        expectTrue(ScreenshotAnnotationHitTest.hits(stamp1, x: 0.2, y: 0.2, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(stamp1, x: 0.4, y: 0.2, threshold: 0.02))
        let movedStamp = stamp1.moved(dx: 0.1, dy: 0.15)
        expectTrue(abs(movedStamp.startX - 0.3) < 0.0001 && abs(movedStamp.startY - 0.35) < 0.0001)
        expectEqual(
            ScreenshotAnnotationRecolor.targetIndex(in: [stamp1, ellipse2], selectedID: stamp1.id, color: .yellow),
            0
        )

        let deletedWithRenumber = ScreenshotAnnotationBatchDelete.delete(
            ids: [stamp1.id],
            from: [stamp1, ellipse2, stamp3],
            renumber: true
        )
        expectEqual(deletedWithRenumber.removedCount, 1)
        expectTrue(deletedWithRenumber.removedAnyNumbered)
        expectEqual(deletedWithRenumber.annotations.map(\.sequenceNumber), [1, 2])

        let deletedWithoutRenumber = ScreenshotAnnotationBatchDelete.delete(
            ids: [stamp1.id],
            from: [stamp1, ellipse2, stamp3],
            renumber: false
        )
        expectEqual(deletedWithoutRenumber.annotations.map(\.sequenceNumber), [2, 3])

        // 3. Ellipse perimeter hit-testing (perimeter hits, interior & bounding-box corner miss).
        // ellipse2 spans x: 0.4...0.8 (cx=0.6, rx=0.2), y: 0.2...0.6 (cy=0.4, ry=0.2)
        expectTrue(ScreenshotAnnotationHitTest.hits(ellipse2, x: 0.8, y: 0.4, threshold: 0.02, selectionAspect: 1), "Right rim hits")
        expectTrue(ScreenshotAnnotationHitTest.hits(ellipse2, x: 0.6, y: 0.2, threshold: 0.02, selectionAspect: 1), "Top rim hits")
        expectFalse(ScreenshotAnnotationHitTest.hits(ellipse2, x: 0.6, y: 0.4, threshold: 0.02, selectionAspect: 1), "Center interior misses")
        expectFalse(ScreenshotAnnotationHitTest.hits(ellipse2, x: 0.4, y: 0.2, threshold: 0.02, selectionAspect: 1), "Bounding-box corner outside ellipse misses")

        // 4. Highlighter freehand & rectangle modes + recolor + round-trip.
        let freeHighlighter = ScreenshotAnnotation(
            kind: .highlighter,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineWidthNormalized: 0.03,
            color: .yellow,
            points: [ScreenshotPoint(x: 0.1, y: 0.5), ScreenshotPoint(x: 0.5, y: 0.5)],
            highlighterStyle: .freehand,
            highlighterOpacity: 0.42
        )
        let rectHighlighter = ScreenshotAnnotation(
            kind: .highlighter,
            startX: 0.6,
            startY: 0.6,
            endX: 0.9,
            endY: 0.8,
            lineWidthNormalized: 0.03,
            color: .purple,
            highlighterStyle: .rectangle,
            highlighterOpacity: 0.99
        )
        expectEqual(rectHighlighter.highlighterOpacity, ScreenshotStyle.highlighterOpacityRange.upperBound)
        expectTrue(ScreenshotAnnotationHitTest.hits(freeHighlighter, x: 0.3, y: 0.5, threshold: 0.02))
        expectFalse(ScreenshotAnnotationHitTest.hits(freeHighlighter, x: 0.3, y: 0.7, threshold: 0.02))
        expectTrue(ScreenshotAnnotationHitTest.hits(rectHighlighter, x: 0.75, y: 0.7, threshold: 0.02), "Rectangle highlighter hits interior")
        expectEqual(
            ScreenshotAnnotationRecolor.targetIndex(in: [freeHighlighter], selectedID: nil, color: .green),
            0
        )

        // 5. Eraser restoreMask mode + layering + non-recolorable + non-hittestable + batch vector delete.
        let mosaic = ScreenshotAnnotation(kind: .mosaic, startX: 0.1, startY: 0.1, endX: 0.3, endY: 0.3)
        let restoreMask = ScreenshotAnnotation(
            kind: .eraser,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineWidthNormalized: 0.04,
            points: [ScreenshotPoint(x: 0.15, y: 0.15), ScreenshotPoint(x: 0.45, y: 0.45)]
        )
        expectFalse(ScreenshotAnnotationHitTest.hits(restoreMask, x: 0.25, y: 0.25, threshold: 0.02))
        expectNil(ScreenshotAnnotationRecolor.targetIndex(in: [stamp1, restoreMask], selectedID: nil, color: .blue))

        let segments = ScreenshotAnnotationLayering.segments(
            from: [stamp1, mosaic, freeHighlighter, restoreMask, ellipse2, rectHighlighter]
        )
        expectEqual(segments.count, 2)
        expectEqual(segments[0].mosaics.map(\.id), [mosaic.id])
        expectEqual(segments[0].highlighters.map(\.id), [freeHighlighter.id])
        expectEqual(segments[0].foregrounds.map(\.id), [stamp1.id])
        expectEqual(segments[0].restoreMask?.id, restoreMask.id)
        expectEqual(segments[1].highlighters.map(\.id), [rectHighlighter.id])
        expectEqual(segments[1].foregrounds.map(\.id), [ellipse2.id])
        expectNil(segments[1].restoreMask)

        // Batch vector eraser deletes multiple hit annotations in one operation and renumbers remaining steps.
        let batchResult = ScreenshotAnnotationBatchDelete.delete(
            ids: [stamp1.id, freeHighlighter.id],
            from: [stamp1, freeHighlighter, ellipse2, stamp3],
            renumber: true
        )
        expectEqual(batchResult.removedCount, 2)
        expectEqual(batchResult.annotations.map(\.id), [ellipse2.id, stamp3.id])
        expectEqual(batchResult.annotations.map(\.sequenceNumber), [1, 2])

        // Annotation Codable round-trip preserves all new fields.
        for sample in [stamp1, ellipse2, freeHighlighter, rectHighlighter, restoreMask] {
            let encoded = try JSONEncoder().encode(sample)
            let decoded = try JSONDecoder().decode(ScreenshotAnnotation.self, from: encoded)
            expectEqual(decoded, sample)
        }
    }

    private static func hdrToneMapperPreservesSdrBandCompressesHighlightsAndHandlesEdgeCases() {
        // 1. Exact black & SDR band [0, 0.80] preserved 1:1 with IEC sRGB OETF.
        let black = HdrToneMapper.toneMapPixel(r: 0, g: 0, b: 0)
        expectTrue(black == (0, 0, 0))
        let midGray = HdrToneMapper.toneMapPixel(r: 0.25, g: 0.25, b: 0.25)
        let expectedMid = UInt8((HdrToneMapper.linearToSrgb(0.25) * 255.0 + 0.5))
        expectEqual(midGray.r, expectedMid)
        expectEqual(midGray.g, expectedMid)
        expectEqual(midGray.b, expectedMid)

        // 2. Anti-normalization with sdrHeadroomScale = 2.5 (e.g. 200 nits / 80 nits):
        // linear 1.25 -> normalized 0.50 (inside [0, 0.80] linear band).
        let scaledMid = HdrToneMapper.toneMapPixel(r: 1.25, g: 1.25, b: 1.25, sdrHeadroomScale: 2.5)
        let expectedScaledMid = UInt8((HdrToneMapper.linearToSrgb(0.5) * 255.0 + 0.5))
        expectEqual(scaledMid.r, expectedScaledMid)

        // 3. Smooth shoulder compression above knee (0.80): monotonic & hue-preserving.
        let hdrLow = HdrToneMapper.toneMapPixel(r: 1.0, g: 0.5, b: 0.25)
        let hdrHigh = HdrToneMapper.toneMapPixel(r: 4.0, g: 2.0, b: 1.0)
        let hdrExtreme = HdrToneMapper.toneMapPixel(r: 16.0, g: 8.0, b: 4.0)
        expectTrue(hdrLow.r < hdrHigh.r && hdrHigh.r <= hdrExtreme.r)
        expectTrue(hdrHigh.r < 255, "Moderate HDR highlight should roll off smoothly without clipping to 255")
        expectTrue(hdrLow.r > hdrLow.g && hdrLow.g > hdrLow.b, "Channel ordering / hue preserved")
        expectTrue(hdrHigh.r > hdrHigh.g && hdrHigh.g > hdrHigh.b, "Channel ordering / hue preserved at 4x HDR")

        // 4. NaN, negative, and +Inf safety.
        expectTrue(HdrToneMapper.toneMapPixel(r: .nan, g: -0.5, b: -.infinity) == (0, 0, 0))
        expectTrue(HdrToneMapper.toneMapPixel(r: .infinity, g: .infinity, b: .infinity) == (255, 255, 255))

        // 5. Strided RGBA16F buffer conversion with padding and unpadded last row.
        let width = 2
        let height = 2
        let srcStride = 20 // >= width * 8 (16), padded
        let dstStride = 12 // >= width * 4 (8), padded
        var srcBytes = [UInt8](repeating: 0, count: srcStride + width * 8)
        let pixelValues: [(Float, Float, Float)] = [
            (0.0, 0.0, 0.0),
            (0.5, 0.25, 0.125),
            (2.0, 1.0, 0.5),
            (8.0, 8.0, 8.0)
        ]
        for row in 0..<height {
            for col in 0..<width {
                let (r, g, b) = pixelValues[row * width + col]
                let offset = row * srcStride + col * 8
                let halves = [
                    HdrToneMapper.halfBitsFromFloat(r),
                    HdrToneMapper.halfBitsFromFloat(g),
                    HdrToneMapper.halfBitsFromFloat(b),
                    HdrToneMapper.halfBitsFromFloat(1.0)
                ]
                for idx in 0..<4 {
                    let v = halves[idx].littleEndian
                    srcBytes[offset + idx * 2] = UInt8(v & 0xFF)
                    srcBytes[offset + idx * 2 + 1] = UInt8((v >> 8) & 0xFF)
                }
            }
        }
        var dstBytes = [UInt8](repeating: 0, count: dstStride + width * 4)
        let converted = srcBytes.withUnsafeBytes { srcPtr in
            dstBytes.withUnsafeMutableBytes { dstPtr in
                HdrToneMapper.convertRGBA16FToRGBA8(
                    source: srcPtr,
                    sourceBytesPerRow: srcStride,
                    destination: dstPtr,
                    destinationBytesPerRow: dstStride,
                    width: width,
                    height: height
                )
            }
        }
        expectTrue(converted)
        expectEqual(dstBytes[0], 0)
        expectEqual(dstBytes[3], 255)
        let expected1 = HdrToneMapper.toneMapPixel(r: 0.5, g: 0.25, b: 0.125)
        expectTrue((dstBytes[4], dstBytes[5], dstBytes[6], dstBytes[7]) == (expected1.r, expected1.g, expected1.b, 255))
        let lastOffset = dstStride + 4
        let expected3 = HdrToneMapper.toneMapPixel(r: 8.0, g: 8.0, b: 8.0)
        expectTrue((dstBytes[lastOffset], dstBytes[lastOffset + 1], dstBytes[lastOffset + 2], dstBytes[lastOffset + 3]) == (expected3.r, expected3.g, expected3.b, 255))

        // 6. RGBA32F conversion check.
        let floats: [Float] = [0.25, 0.5, 0.75, 1.0]
        var rgba8 = [UInt8](repeating: 0, count: 4)
        let okFloat = floats.withUnsafeBytes { s in
            rgba8.withUnsafeMutableBytes { d in
                HdrToneMapper.convertRGBAFloatToRGBA8(
                    source: s,
                    sourceBytesPerRow: 16,
                    destination: d,
                    destinationBytesPerRow: 4,
                    width: 1,
                    height: 1
                )
            }
        }
        expectTrue(okFloat)
        let expectedFloat = HdrToneMapper.toneMapPixel(r: 0.25, g: 0.5, b: 0.75)
        expectTrue((rgba8[0], rgba8[1], rgba8[2], rgba8[3]) == (expectedFloat.r, expectedFloat.g, expectedFloat.b, 255))
    }

    private static func hdrToneMapperOptimizedPathsMatchReferenceBitExact() {
        // 1. Exhaustive check across all 65,536 IEEE-754 binary16 bit patterns for both scale=1.0 and scale=2.5.
        let totalHalfPatterns = 65_536
        var halfSrc = [UInt16](repeating: 0, count: totalHalfPatterns * 4)
        for bits in 0..<totalHalfPatterns {
            let u = UInt16(bits)
            let base = bits * 4
            halfSrc[base] = u
            halfSrc[base + 1] = u
            halfSrc[base + 2] = u
            halfSrc[base + 3] = 0x3C00
        }
        for scale in [1.0, 2.5] {
            var halfDst = [UInt8](repeating: 0, count: totalHalfPatterns * 4)
            let ok = halfSrc.withUnsafeBytes { s in
                halfDst.withUnsafeMutableBytes { d in
                    HdrToneMapper.convertRGBA16FToRGBA8(
                        source: s,
                        sourceBytesPerRow: 256 * 8,
                        destination: d,
                        destinationBytesPerRow: 256 * 4,
                        width: 256,
                        height: 256,
                        sdrHeadroomScale: scale
                    )
                }
            }
            expectTrue(ok)
            for bits in 0..<totalHalfPatterns {
                let f = HdrToneMapper.floatFromHalfBits(UInt16(bits))
                let expected = HdrToneMapper.toneMapPixel(r: f, g: f, b: f, sdrHeadroomScale: scale)
                let off = bits * 4
                if halfDst[off] != expected.r || halfDst[off + 1] != expected.g || halfDst[off + 2] != expected.b || halfDst[off + 3] != 255 {
                    expectTrue(false, "Mismatch at half bits \(bits) (scale=\(scale)): got (\(halfDst[off]), \(halfDst[off + 1]), \(halfDst[off + 2])) expected \(expected)")
                    break
                }
            }
        }

        // 2. Large padded strided buffer (> parallel threshold) for both RGBA16F and RGBA32F.
        let width = 512
        let height = 256
        let srcHalfStride = width * 8 + 16
        let dstStride = width * 4 + 12
        var paddedHalfSrc = [UInt8](repeating: 0, count: (height - 1) * srcHalfStride + width * 8)
        var paddedHalfDst = [UInt8](repeating: 0, count: (height - 1) * dstStride + width * 4)

        let srcFloatStride = width * 16 + 16
        var paddedFloatSrc = [UInt8](repeating: 0, count: (height - 1) * srcFloatStride + width * 16)
        var paddedFloatDst = [UInt8](repeating: 0, count: (height - 1) * dstStride + width * 4)

        let palette: [(Float, Float, Float)] = [
            (-0.5, 0.0, 0.001),
            (0.002, 0.0031308, 0.004),
            (0.18, 0.5, 0.799),
            (0.80, 0.85, 1.25),
            (2.4, 1.2, 0.6),
            (12.0, 6.0, 3.0),
            (.nan, -.infinity, .infinity)
        ]

        paddedHalfSrc.withUnsafeMutableBytes { halfRaw in
            paddedFloatSrc.withUnsafeMutableBytes { floatRaw in
                guard let halfBase = halfRaw.baseAddress, let floatBase = floatRaw.baseAddress else { return }
                for row in 0..<height {
                    let hRow = halfBase.advanced(by: row * srcHalfStride).assumingMemoryBound(to: UInt16.self)
                    let fRow = floatBase.advanced(by: row * srcFloatStride).assumingMemoryBound(to: Float.self)
                    for col in 0..<width {
                        let sample = palette[(row * 7 + col) % palette.count]
                        let hIdx = col * 4
                        hRow[hIdx] = HdrToneMapper.halfBitsFromFloat(sample.0)
                        hRow[hIdx + 1] = HdrToneMapper.halfBitsFromFloat(sample.1)
                        hRow[hIdx + 2] = HdrToneMapper.halfBitsFromFloat(sample.2)
                        hRow[hIdx + 3] = HdrToneMapper.halfBitsFromFloat(1.0)

                        fRow[hIdx] = sample.0
                        fRow[hIdx + 1] = sample.1
                        fRow[hIdx + 2] = sample.2
                        fRow[hIdx + 3] = 1.0
                    }
                }
            }
        }

        let halfOK = paddedHalfSrc.withUnsafeBytes { s in
            paddedHalfDst.withUnsafeMutableBytes { d in
                HdrToneMapper.convertRGBA16FToRGBA8(
                    source: s,
                    sourceBytesPerRow: srcHalfStride,
                    destination: d,
                    destinationBytesPerRow: dstStride,
                    width: width,
                    height: height
                )
            }
        }
        expectTrue(halfOK)

        let floatOK = paddedFloatSrc.withUnsafeBytes { s in
            paddedFloatDst.withUnsafeMutableBytes { d in
                HdrToneMapper.convertRGBAFloatToRGBA8(
                    source: s,
                    sourceBytesPerRow: srcFloatStride,
                    destination: d,
                    destinationBytesPerRow: dstStride,
                    width: width,
                    height: height
                )
            }
        }
        expectTrue(floatOK)

        for row in 0..<height {
            for col in 0..<width {
                let sample = palette[(row * 7 + col) % palette.count]
                let hr = HdrToneMapper.floatFromHalfBits(HdrToneMapper.halfBitsFromFloat(sample.0))
                let hg = HdrToneMapper.floatFromHalfBits(HdrToneMapper.halfBitsFromFloat(sample.1))
                let hb = HdrToneMapper.floatFromHalfBits(HdrToneMapper.halfBitsFromFloat(sample.2))
                let expectedHalf = HdrToneMapper.toneMapPixel(r: hr, g: hg, b: hb)
                let expectedFloat = HdrToneMapper.toneMapPixel(r: sample.0, g: sample.1, b: sample.2)
                let dstOff = row * dstStride + col * 4
                if paddedHalfDst[dstOff] != expectedHalf.r
                    || paddedHalfDst[dstOff + 1] != expectedHalf.g
                    || paddedHalfDst[dstOff + 2] != expectedHalf.b
                    || paddedHalfDst[dstOff + 3] != 255 {
                    expectTrue(false, "Parallel RGBA16F mismatch at (\(row),\(col))")
                    return
                }
                if paddedFloatDst[dstOff] != expectedFloat.r
                    || paddedFloatDst[dstOff + 1] != expectedFloat.g
                    || paddedFloatDst[dstOff + 2] != expectedFloat.b
                    || paddedFloatDst[dstOff + 3] != 255 {
                    expectTrue(false, "Parallel RGBA32F mismatch at (\(row),\(col))")
                    return
                }
            }
        }
    }

    private static func hdrHighlightGateKeepsSdrFramesAwayFromToneMapping() {
        // Regression: the knee turns SDR white gray (243), and MacBook displays report EDR headroom even
        // without HDR content, so only frames with real highlights above SDR white may be tone-mapped.
        let toneMappedWhite = HdrToneMapper.toneMapPixel(r: 1, g: 1, b: 1)
        expectEqual(toneMappedWhite.r, 243)

        func makeFrame(
            width: Int,
            height: Int,
            strideHalves: Int,
            padding: UInt16,
            pixel: (Int, Int) -> (Float, Float, Float, Float)
        ) -> [UInt16] {
            var halves = [UInt16](repeating: padding, count: (height - 1) * strideHalves + width * 4)
            for row in 0..<height {
                for col in 0..<width {
                    let value = pixel(row, col)
                    let base = row * strideHalves + col * 4
                    halves[base] = HdrToneMapper.halfBitsFromFloat(value.0)
                    halves[base + 1] = HdrToneMapper.halfBitsFromFloat(value.1)
                    halves[base + 2] = HdrToneMapper.halfBitsFromFloat(value.2)
                    halves[base + 3] = HdrToneMapper.halfBitsFromFloat(value.3)
                }
            }
            return halves
        }

        func countHighlights(
            _ halves: [UInt16],
            width: Int,
            height: Int,
            strideHalves: Int,
            sdrHeadroomScale: Double = HdrToneMapper.defaultSdrHeadroomScale
        ) -> Int? {
            halves.withUnsafeBytes {
                HdrToneMapper.countHighlightPixelsRGBA16F(
                    source: $0,
                    sourceBytesPerRow: strideHalves * 2,
                    width: width,
                    height: height,
                    sdrHeadroomScale: sdrHeadroomScale
                )
            }
        }

        // 1. SDR white, its half-float rounding, in-gamut P3, NaN/negative, alpha and row padding never count.
        let samples: [(Float, Float, Float, Float)] = [
            (1.0, 1.0, 1.0, 1.0),
            (1.0009766, 1.0009766, 1.0009766, 1.0),
            (0.9985, 0.2, 0.1, 1.0),
            (0.0, 0.0, 0.0, 8.0),
            (.nan, -2.0, 0.5, 1.0),
            (1.02, 0.5, 0.5, 1.0),
            (3.0, 3.0, 3.0, 1.0),
            (.infinity, 0.0, 0.0, 1.0)
        ]
        let mixed = makeFrame(width: 4, height: 2, strideHalves: 4 * 4 + 6, padding: HdrToneMapper.halfBitsFromFloat(3.0)) {
            samples[$0 * 4 + $1]
        }
        expectEqual(countHighlights(mixed, width: 4, height: 2, strideHalves: 22), 3)

        // 2. The threshold follows the SDR white level when the source is not normalized to 1.0.
        let scaled = makeFrame(width: 2, height: 1, strideHalves: 8, padding: 0) {
            $1 == 0 ? (2.5, 2.5, 2.5, 1.0) : (2.6, 1.0, 1.0, 1.0)
        }
        expectEqual(countHighlights(scaled, width: 2, height: 1, strideHalves: 8, sdrHeadroomScale: 2.5), 1)

        // 3. Invalid geometry is rejected instead of reading out of bounds.
        expectNil(countHighlights(mixed, width: 4, height: 2, strideHalves: 15))
        expectNil(countHighlights(mixed, width: 4, height: 3, strideHalves: 22))

        // 4. A large all-white frame (parallel bands) has no highlights and is never tone-mapped.
        let width = 512
        let height = 256
        let strideHalves = width * 4 + 8
        let white = makeFrame(width: width, height: height, strideHalves: strideHalves, padding: 0x7C00) { _, _ in
            (1.0, 1.0, 1.0, 1.0)
        }
        let whiteCount = countHighlights(white, width: width, height: height, strideHalves: strideHalves)
        expectEqual(whiteCount, 0)
        expectFalse(HdrToneMapper.shouldToneMap(highlightPixelCount: whiteCount ?? -1, width: width, height: height))

        // 5. Parallel bands count exactly the injected highlights.
        let sparse = makeFrame(width: width, height: height, strideHalves: strideHalves, padding: 0x7C00) { row, col in
            (row * width + col) % 97 == 0 ? (1.5, 1.2, 1.0, 1.0) : (0.9, 0.9, 0.9, 1.0)
        }
        expectEqual(countHighlights(sparse, width: width, height: height, strideHalves: strideHalves), 1352)

        // 6. Highlights must cover at least 0.1 % of the frame; a few stray pixels are clipped instead.
        expectFalse(HdrToneMapper.shouldToneMap(highlightPixelCount: 5621, width: 2940, height: 1912))
        expectTrue(HdrToneMapper.shouldToneMap(highlightPixelCount: 5622, width: 2940, height: 1912))
        expectTrue(HdrToneMapper.shouldToneMap(highlightPixelCount: 1, width: 10, height: 10))
        expectFalse(HdrToneMapper.shouldToneMap(highlightPixelCount: 0, width: 10, height: 10))
    }

    private static func screenshotCaptureFlightStateCoalescesInFlightAndSupportsCancel() {
        var flight = ScreenshotCaptureFlightState()
        expectFalse(flight.isInFlight)

        let firstToken = UUID()
        let firstDecision = flight.requestStart(
            intent: ScreenshotCaptureIntent(autoOpenOCR: false, preset: nil),
            token: firstToken
        )
        expectEqual(firstDecision, .begin(token: firstToken))
        expectTrue(flight.isInFlight)

        let preset = ScreenshotQuickPreset(name: "Copy", action: .copy, applyStyle: false)
        let secondToken = UUID()
        let secondDecision = flight.requestStart(
            intent: ScreenshotCaptureIntent(autoOpenOCR: true, preset: preset),
            token: secondToken
        )
        expectEqual(secondDecision, .coalesced(activeToken: firstToken))
        expectTrue(flight.isInFlight)

        // Stale token cannot complete or clear the active flight.
        expectEqual(flight.complete(token: secondToken), nil)
        expectTrue(flight.isInFlight)
        flight.finishIfMatching(token: secondToken)
        expectTrue(flight.isInFlight)

        // Active token completes and receives the latest coalesced intent.
        let completed = flight.complete(token: firstToken)
        expectEqual(completed, ScreenshotCaptureIntent(autoOpenOCR: true, preset: preset))
        expectFalse(flight.isInFlight)

        // Cancel invalidates in-flight token so completion is rejected and a fresh start can begin.
        let thirdToken = UUID()
        expectEqual(
            flight.requestStart(intent: ScreenshotCaptureIntent(autoOpenOCR: false), token: thirdToken),
            .begin(token: thirdToken)
        )
        flight.cancel()
        expectFalse(flight.isInFlight)
        expectEqual(flight.complete(token: thirdToken), nil)

        let fourthToken = UUID()
        expectEqual(
            flight.requestStart(intent: ScreenshotCaptureIntent(autoOpenOCR: true), token: fourthToken),
            .begin(token: fourthToken)
        )
        flight.finishIfMatching(token: fourthToken)
        expectFalse(flight.isInFlight)

        // Post-selection actions (.translate / .record / .ocr) coalesce latest-wins and preserve autoOpenOCR bridge.
        let translateToken = UUID()
        expectEqual(
            flight.requestStart(
                intent: ScreenshotCaptureIntent(postSelectionAction: .translate),
                token: translateToken
            ),
            .begin(token: translateToken)
        )
        let coalescedRecordToken = UUID()
        expectEqual(
            flight.requestStart(
                intent: ScreenshotCaptureIntent(postSelectionAction: .record),
                token: coalescedRecordToken
            ),
            .coalesced(activeToken: translateToken)
        )
        let completedRecord = flight.complete(token: translateToken)
        expectEqual(completedRecord, ScreenshotCaptureIntent(postSelectionAction: .record))
        expectFalse(completedRecord?.autoOpenOCR ?? true)

        var ocrIntent = ScreenshotCaptureIntent(postSelectionAction: .ocr)
        expectTrue(ocrIntent.autoOpenOCR)
        ocrIntent.autoOpenOCR = false
        expectEqual(ocrIntent.postSelectionAction, .none)
    }

    private static func multiDisplayGeometryPlansSingleAndCrossDisplaySlicesAndClampsPins() {
        let retina = ScreenshotDisplayDescriptor(
            displayID: 1,
            frame: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            backingScaleFactor: 2.0,
            pixelWidth: 2880,
            pixelHeight: 1800
        )
        let external1080p = ScreenshotDisplayDescriptor(
            displayID: 2,
            frame: ScreenshotRect(x: 1440, y: 0, width: 1920, height: 1080),
            backingScaleFactor: 1.0,
            pixelWidth: 1920,
            pixelHeight: 1080
        )
        let displays = [retina, external1080p]

        // 1. Single-display selection stays single-slice.
        let singlePlan = ScreenshotMultiDisplayGeometry.plan(
            selection: ScreenshotRect(x: 100, y: 100, width: 400, height: 300),
            displays: displays
        )
        expectTrue(singlePlan != nil)
        expectTrue(singlePlan!.isSingleDisplay)
        expectEqual(singlePlan!.slices.first?.displayID, 1)

        // 2. Cross-display selection across Retina (2x) and 1080p (1x) composites at 2x without edge gap.
        let crossSelection = ScreenshotRect(x: 1340, y: 200, width: 300, height: 200)
        let crossPlan = ScreenshotMultiDisplayGeometry.plan(selection: crossSelection, displays: displays)
        expectTrue(crossPlan != nil)
        expectFalse(crossPlan!.isSingleDisplay)
        expectEqual(crossPlan!.targetScale, 2.0)
        expectEqual(crossPlan!.canvasPixelWidth, 600)
        expectEqual(crossPlan!.canvasPixelHeight, 400)
        expectEqual(crossPlan!.slices.count, 2)

        let leftSlice = crossPlan!.slices[0]
        let rightSlice = crossPlan!.slices[1]
        expectEqual(leftSlice.displayID, 1)
        expectEqual(rightSlice.displayID, 2)
        // Left slice: 100pt * 2 = 200px wide; right slice: 200pt * 2 = 400px wide; exact abutment at x=200.
        expectEqual(leftSlice.destinationPixelRect.minX, 0)
        expectEqual(leftSlice.destinationPixelRect.maxX, 200)
        expectEqual(rightSlice.destinationPixelRect.minX, 200)
        expectEqual(rightSlice.destinationPixelRect.maxX, 600)
        // Source crop pixel width: 100pt on 2x -> 200px; 200pt on 1x -> 200px.
        expectEqual(leftSlice.sourceCropPixelRect.width, 200)
        expectEqual(rightSlice.sourceCropPixelRect.width, 200)

        // 3. Primary display picks pointer display or largest overlap.
        expectEqual(
            ScreenshotMultiDisplayGeometry.primaryDisplayID(for: crossSelection, in: displays, pointer: (1500, 300)),
            2
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.primaryDisplayID(for: crossSelection, in: displays, pointer: nil),
            2
        )

        // 4. Pin origin clamping onto connected visible screen bounds.
        let clamped = ScreenshotMultiDisplayGeometry.clampPinOrigin(
            originX: 9000,
            originY: -500,
            width: 300,
            height: 200,
            visibleFrames: [ScreenshotRect(x: 0, y: 0, width: 1440, height: 875)]
        )
        expectTrue(clamped.x <= 1440 - 40)
        expectTrue(clamped.y >= -200 + 40)

        // 5. Auto-snap fullScreen fallback resolves to the single display under the pointer (not multi-display union).
        let builtIn = ScreenshotRect(x: 0, y: 0, width: 1440, height: 900)
        let external = ScreenshotRect(x: 1440, y: 0, width: 2560, height: 1440)
        let union = ScreenshotMultiDisplayGeometry.unionBounds(of: [builtIn, external])
        expectEqual(
            ScreenshotMultiDisplayGeometry.displayFrame(atX: 500, y: 400, in: [builtIn, external], fallback: union),
            builtIn
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.displayFrame(atX: 1440, y: 400, in: [builtIn, external], fallback: union),
            external
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.displayFrame(atX: 2800, y: 900, in: [builtIn, external], fallback: union),
            external
        )
        // Outer right/top edge clamps to the nearest display rather than falling back to the union.
        expectEqual(
            ScreenshotMultiDisplayGeometry.displayFrame(atX: 4000, y: 1440, in: [builtIn, external], fallback: union),
            external
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.displayFrame(atX: 100, y: 100, in: [], fallback: union),
            union
        )
    }

    private static func pinPersistenceModelsRoundTripCorruptFallbackAndClosedPruning() throws {
        // 1. Corrupt manifest JSON falls back cleanly to an empty manifest.
        let corrupt = PinManifest.decodeSafely(from: Data("{broken json".utf8))
        expectTrue(corrupt.openPins.isEmpty)
        expectTrue(corrupt.recentlyClosedPins.isEmpty)

        // 2. Round-trip with M2 annotations + clamping.
        var manifest = PinManifest()
        let pin1ID = UUID()
        let pin1 = PersistedPinRecord(
            id: pin1ID,
            selectionWidthPoints: 320,
            annotations: [
                ScreenshotAnnotation(kind: .stepStamp, startX: 0.2, startY: 0.3, endX: 0.2, endY: 0.3, sequenceNumber: 1),
                ScreenshotAnnotation(kind: .highlighter, startX: 0.1, startY: 0.5, endX: 0.8, endY: 0.6, highlighterStyle: .rectangle, highlighterOpacity: 0.4)
            ],
            style: ScreenshotStyle(cornerRadius: 12, hdrToneMappingEnabled: false),
            frameOriginX: 120,
            frameOriginY: 240,
            displayWidth: 320,
            displayHeight: 180,
            zoom: 10.0, // clamps to 4.0
            opacity: 0.05, // clamps to 0.2
            recordID: UUID()
        )
        expectEqual(pin1.zoom, 4.0)
        expectEqual(pin1.opacity, 0.2)
        manifest.upsertOpen(pin1)

        let data = try manifest.encodeData()
        let decoded = PinManifest.decodeSafely(from: data)
        expectEqual(decoded.openPins.count, 1)
        expectEqual(decoded.openPins[0].annotations.count, 2)
        expectEqual(decoded.openPins[0].style.cornerRadius, 12)
        expectEqual(decoded.openPins[0].style.hdrToneMappingEnabled, false)

        // 3. Closing >5 pins keeps only the 5 most recently closed pins and detects orphaned PNGs.
        var closingManifest = PinManifest()
        var closedIDs: [UUID] = []
        for idx in 0..<7 {
            let id = UUID()
            closedIDs.append(id)
            closingManifest.upsertOpen(
                PersistedPinRecord(
                    id: id,
                    selectionWidthPoints: 100,
                    frameOriginX: Double(idx * 10),
                    frameOriginY: 0,
                    displayWidth: 100,
                    displayHeight: 100
                )
            )
            closingManifest.closePin(id: id, closedAt: Date(timeIntervalSince1970: Double(1000 + idx)))
        }
        expectEqual(closingManifest.openPins.count, 0)
        expectEqual(closingManifest.recentlyClosedPins.count, 5)
        expectEqual(closingManifest.recentlyClosedPins.first?.id, closedIDs.last)
        let orphans = closingManifest.orphanedImageFileNames(
            existingFiles: closedIDs.map { "\($0.uuidString).png" } + ["manifest.json"]
        )
        expectEqual(Set(orphans), Set(["\(closedIDs[0].uuidString).png", "\(closedIDs[1].uuidString).png"]))

        // 4. Reopen pops most recently closed back into openPins.
        let popped = closingManifest.popMostRecentClosed()
        expectEqual(popped?.id, closedIDs.last)
        expectEqual(closingManifest.openPins.count, 1)
        expectEqual(closingManifest.recentlyClosedPins.count, 4)

        // 5. PinZoomPolicy handles trackpad pinch, smooth/momentum scroll, horizontal ignore, and smart magnify.
        expectTrue(PinZoomPolicy.scaleAfterMagnification(current: 1.0, magnification: 0.2) > 1.2)
        expectTrue(PinZoomPolicy.scaleAfterMagnification(current: 1.0, magnification: -0.2) < 0.85)
        expectEqual(PinZoomPolicy.scaleAfterMagnification(current: 3.8, magnification: 0.5), 4.0)
        expectEqual(PinZoomPolicy.scaleAfterMagnification(current: 0.4, magnification: -0.5), 0.35)
        expectEqual(PinZoomPolicy.scaleAfterMagnification(current: 1.5, magnification: .nan), 1.5)

        expectTrue(
            (PinZoomPolicy.scaleAfterScroll(
                current: 1.0,
                deltaY: 12,
                deltaX: 0,
                isDirectionInverted: true,
                hasPreciseDeltas: true,
                isMomentum: false
            ) ?? 0) > 1.0
        )
        expectTrue(
            (PinZoomPolicy.scaleAfterScroll(
                current: 1.0,
                deltaY: 5,
                deltaX: 0,
                isDirectionInverted: false,
                hasPreciseDeltas: false,
                isMomentum: false
            ) ?? 2.0) < 1.0
        )
        expectEqual(
            PinZoomPolicy.scaleAfterScroll(
                current: 1.2,
                deltaY: 10,
                deltaX: 0,
                isDirectionInverted: true,
                hasPreciseDeltas: true,
                isMomentum: true
            ),
            nil
        )
        expectEqual(
            PinZoomPolicy.scaleAfterScroll(
                current: 1.2,
                deltaY: 4,
                deltaX: 12,
                isDirectionInverted: true,
                hasPreciseDeltas: true,
                isMomentum: false
            ),
            nil
        )
        expectEqual(PinZoomPolicy.scaleAfterSmartMagnify(current: 1.0), 1.5)
        expectEqual(PinZoomPolicy.scaleAfterSmartMagnify(current: 1.5), 1.0)
        expectEqual(PinZoomPolicy.scaleAfterSmartMagnify(current: 0.6), 1.0)

        // 6. PinZoomPolicy.zoomedImageOrigin keeps pointer pixel glued across zoom in + zoom out (zero drift).
        let baseRect = ScreenshotRect(x: 200, y: 120, width: 600, height: 400)
        let pointerX = 650.0 // u = 0.75
        let pointerY = 220.0 // v = 0.25
        let zoomedOrigin = PinZoomPolicy.zoomedImageOrigin(
            currentImageRect: baseRect,
            newWidth: baseRect.width * 3.5,
            newHeight: baseRect.height * 3.5,
            anchorX: pointerX,
            anchorY: pointerY
        )
        let zoomedRect = ScreenshotRect(
            x: zoomedOrigin.x,
            y: zoomedOrigin.y,
            width: baseRect.width * 3.5,
            height: baseRect.height * 3.5
        )
        expectTrue(abs((pointerX - zoomedRect.minX) / zoomedRect.width - 0.75) < 0.0001)
        expectTrue(abs((pointerY - zoomedRect.minY) / zoomedRect.height - 0.25) < 0.0001)

        let restoredOrigin = PinZoomPolicy.zoomedImageOrigin(
            currentImageRect: zoomedRect,
            newWidth: baseRect.width,
            newHeight: baseRect.height,
            anchorX: pointerX,
            anchorY: pointerY
        )
        expectTrue(abs(restoredOrigin.x - baseRect.minX) < 0.0001)
        expectTrue(abs(restoredOrigin.y - baseRect.minY) < 0.0001)

        // Anchor outside image bounds clamps to [0, 1].
        let clampedAnchorOrigin = PinZoomPolicy.zoomedImageOrigin(
            currentImageRect: baseRect,
            newWidth: 300,
            newHeight: 200,
            anchorX: 50,
            anchorY: 700
        )
        expectTrue(abs(clampedAnchorOrigin.x - 50) < 0.0001)
        expectTrue(abs(clampedAnchorOrigin.y - 500) < 0.0001)

        // 7. PinZoomPolicy.settledImageOrigin settles shrunken/offscreen pins cleanly without moving well-placed pins.
        let visibleScreen = ScreenshotRect(x: 0, y: 0, width: 1440, height: 875)
        let insideRect = ScreenshotRect(x: 100, y: 100, width: 500, height: 400)
        let untouched = PinZoomPolicy.settledImageOrigin(for: insideRect, in: visibleScreen, margin: 8)
        expectTrue(abs(untouched.x - insideRect.minX) < 0.0001)
        expectTrue(abs(untouched.y - insideRect.minY) < 0.0001)

        let offEdgeRect = ScreenshotRect(x: -120, y: 600, width: 400, height: 350)
        let settledEdge = PinZoomPolicy.settledImageOrigin(for: offEdgeRect, in: visibleScreen, margin: 8)
        expectTrue(abs(settledEdge.x - 8) < 0.0001)
        expectTrue(abs(settledEdge.y - (875 - 8 - 350)) < 0.0001)

        let oversizedCovering = ScreenshotRect(x: -200, y: -150, width: 1800, height: 1200)
        let settledOversized = PinZoomPolicy.settledImageOrigin(for: oversizedCovering, in: visibleScreen, margin: 8)
        expectTrue(abs(settledOversized.x - (-200)) < 0.0001)
        expectTrue(abs(settledOversized.y - (-150)) < 0.0001)

        let oversizedWithGap = ScreenshotRect(x: 200, y: -100, width: 1800, height: 1200)
        let settledGap = PinZoomPolicy.settledImageOrigin(for: oversizedWithGap, in: visibleScreen, margin: 8)
        expectTrue(abs(settledGap.x - 0) < 0.0001)
        expectTrue(abs(settledGap.y - (-100)) < 0.0001)
    }

    private static func m3m4ConfigCompatibilityAndUnboundClickThroughHotKey() throws {
        // 1. Legacy v0.21.2 JSON without M3/M4 keys decodes with safe defaults and schemaVersion = 1.
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "records": [],
          "todos": [],
          "qrCodes": [],
          "settings": {
            "schemaVersion": 1,
            "screenshotStyle": {
              "cornerRadius": 8,
              "shadowEnabled": true
            }
          }
        }
        """
        let decodedDB = try JSONDecoder().decode(PersistentDatabase.self, from: Data(legacyJSON.utf8))
        let settings = decodedDB.settings.domainSettings
        expectEqual(decodedDB.settings.schemaVersion, 1)
        expectTrue(settings.screenshotStyle.hdrToneMappingEnabled)
        expectTrue(settings.restorePinsOnLaunch)
        expectEqual(settings.pinClickThroughToggleHotKey, .pinClickThroughToggleDefault)

        // 2. Custom values and explicit unset round-trip cleanly (clearing stays .unset, does not snap back to default).
        let toggleKey = HotKey(keyCode: 35, modifierFlags: HotKey.screenshotDefault.modifierFlags)
        var customSettings = AppSettings()
        customSettings.screenshotStyle.hdrToneMappingEnabled = false
        customSettings.restorePinsOnLaunch = false
        customSettings.pinClickThroughToggleHotKey = toggleKey

        let encoded = try JSONEncoder().encode(PersistentDatabase(settings: PersistentSettings(settings: customSettings)))
        let roundTripped = try JSONDecoder().decode(PersistentDatabase.self, from: encoded).settings.domainSettings
        expectFalse(roundTripped.screenshotStyle.hdrToneMappingEnabled)
        expectFalse(roundTripped.restorePinsOnLaunch)
        expectEqual(roundTripped.pinClickThroughToggleHotKey, toggleKey)

        var clearedSettings = AppSettings()
        clearedSettings.pinClickThroughToggleHotKey = .unset
        let clearedEncoded = try JSONEncoder().encode(PersistentDatabase(settings: PersistentSettings(settings: clearedSettings)))
        let clearedRoundTripped = try JSONDecoder().decode(PersistentDatabase.self, from: clearedEncoded).settings.domainSettings
        expectEqual(clearedRoundTripped.pinClickThroughToggleHotKey, .unset)

        // 3. Conflict resolution: default toggle shortcut never steals an existing slot; screenshot stays protected.
        var set = HotKeyAssignmentSet.from(settings: AppSettings())
        expectEqual(set.pinClickThroughToggle, .pinClickThroughToggleDefault)
        let conflictResult = HotKeyAssignmentPolicy.assign(set.screenshot, to: .pinClickThroughToggle, in: set)
        expectTrue(conflictResult.rejected)
        expectEqual(conflictResult.blockedBy, .screenshot)

        set.pinClickThroughToggle = set.screenshot
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(set)
        expectEqual(sanitized.set.screenshot, AppSettings().screenshotHotKey)
        expectEqual(sanitized.set.pinClickThroughToggle, .unset)

        var customExisting = AppSettings()
        customExisting.collageHotKey = .pinClickThroughToggleDefault
        let sanitizedCustom = HotKeyAssignmentPolicy.sanitizeLoaded(HotKeyAssignmentSet.from(settings: customExisting))
        expectEqual(sanitizedCustom.set.collage, .pinClickThroughToggleDefault)
        expectEqual(sanitizedCustom.set.pinClickThroughToggle, .unset)
    }

    private static func testUpdateChannelPolicy() {
        expectEqual(UpdateChannelPolicy.allowedChannels(receivesBetaUpdates: false), [])
        expectEqual(UpdateChannelPolicy.allowedChannels(receivesBetaUpdates: true), ["beta"])
        expectFalse(UpdateChannelPolicy.isBetaVersion(nil))
        expectFalse(UpdateChannelPolicy.isBetaVersion(""))
        expectFalse(UpdateChannelPolicy.isBetaVersion("0.22.1"))
        expectFalse(UpdateChannelPolicy.isBetaVersion("v0.22.1"))
        expectFalse(UpdateChannelPolicy.isBetaVersion("0.23.0-rc.1"))
        expectTrue(UpdateChannelPolicy.isBetaVersion("0.23.0-beta.1"))
        expectTrue(UpdateChannelPolicy.isBetaVersion("v0.23.0-beta.2"))
        expectTrue(UpdateChannelPolicy.isBetaVersion(" 0.23.0-BETA.1 "))
    }

    private static func pickedColorSamplingHandles24BitRGBAndOutOfBoundsLoupe() {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let width = 3
        let height = 3
        let bytesPerRow = width * 3
        var bytes = [UInt8]()
        bytes.reserveCapacity(height * bytesPerRow)
        for _ in 0..<(width * height) {
            bytes.append(40)
            bytes.append(100)
            bytes.append(200)
        }
        let data = Data(bytes) as CFData
        let provider = CGDataProvider(data: data)!
        let rgb24 = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: bytesPerRow,
            space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!

        let expected = PickedColor(r: 40, g: 100, b: 200)
        expectEqual(PickedColorSampling.samplePixel(from: rgb24, x: 1, y: 1), expected)

        let centerRegion = PickedColorSampling.sampleRegion(from: rgb24, centerX: 1, centerY: 1, radius: 1)
        expectEqual(centerRegion.center, expected)
        expectEqual(centerRegion.loupe.count, 9)
        expectTrue(centerRegion.loupe.allSatisfy { $0 == expected })

        // Edge sampling clamps out-of-bounds pixels consistently with samplePixel.
        let cornerRegion = PickedColorSampling.sampleRegion(from: rgb24, centerX: 0, centerY: 0, radius: 1)
        expectEqual(cornerRegion.center, expected)
        expectEqual(cornerRegion.loupe.count, 9)
        expectTrue(cornerRegion.loupe.allSatisfy { $0 == expected })
    }

    private static func occludedWindowSettingAndSpatialIndexZOrderOcclusion() throws {
        expectFalse(ScreenshotStyle.default.captureOccludedWindows)

        let legacyJSON = Data(#"{"cornerRadius":8,"shadowEnabled":true}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(ScreenshotStyle.self, from: legacyJSON)
        expectFalse(legacyDecoded.captureOccludedWindows)

        var enabledSettings = AppSettings()
        enabledSettings.screenshotStyle.captureOccludedWindows = true
        let encoded = try JSONEncoder().encode(PersistentDatabase(settings: PersistentSettings(settings: enabledSettings)))
        let roundTripped = try JSONDecoder().decode(PersistentDatabase.self, from: encoded).settings.domainSettings
        expectTrue(roundTripped.screenshotStyle.captureOccludedWindows)

        let upper = ScreenshotSpatialIndex.WindowEntry(
            windowID: 101,
            rect: ScreenshotRect(x: 100, y: 100, width: 300, height: 300),
            processID: 1
        )
        let lowerOverlapped = ScreenshotSpatialIndex.WindowEntry(
            windowID: 102,
            rect: ScreenshotRect(x: 250, y: 150, width: 400, height: 300),
            processID: 2
        )
        let lowerExposed = ScreenshotSpatialIndex.WindowEntry(
            windowID: 103,
            rect: ScreenshotRect(x: 700, y: 100, width: 200, height: 200),
            processID: 3
        )
        let index = ScreenshotSpatialIndex(windows: [upper, lowerOverlapped, lowerExposed])

        expectFalse(index.isOccluded(windowID: 101))
        expectTrue(index.isOccluded(windowID: 102))
        expectFalse(index.isOccluded(windowID: 103))
        expectFalse(index.isOccluded(windowID: 999))

        // Partially occluded element inside lowerOverlapped vs fully exposed button inside lowerOverlapped.
        let partiallyCoveredElement = ScreenshotRect(x: 350, y: 200, width: 200, height: 80)
        let fullyExposedButton = ScreenshotRect(x: 450, y: 200, width: 120, height: 40)
        expectTrue(index.isOccluded(windowID: 102, in: partiallyCoveredElement))
        expectFalse(index.isOccluded(windowID: 102, in: fullyExposedButton))

        // Hit-test Z-order remains strictly unchanged when pointer moves from lower window back onto upper window.
        expectEqual(index.window(atX: 500, y: 250)?.windowID, 102)
        expectEqual(index.window(atX: 350, y: 250)?.windowID, 101)

        // Own normal-level titled windows (Settings / Collage) participate in snapping and lower-window occlusion,
        // while own borderless/elevated panels stay excluded unless debug allowSelfSnap is enabled.
        let ownPID: Int32 = 777
        let settingsWinID: UInt32 = 501
        let drawerWinID: UInt32 = 502
        let overlayWinID: UInt32 = 503
        expectTrue(
            ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                windowID: settingsWinID,
                ownerPID: ownPID,
                ownPID: ownPID,
                layer: 0,
                snappableSelfWindowIDs: [settingsWinID]
            )
        )
        expectFalse(
            ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                windowID: drawerWinID,
                ownerPID: ownPID,
                ownPID: ownPID,
                layer: 3,
                snappableSelfWindowIDs: [settingsWinID]
            )
        )
        expectFalse(
            ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                windowID: overlayWinID,
                ownerPID: ownPID,
                ownPID: ownPID,
                layer: 0,
                snappableSelfWindowIDs: [settingsWinID]
            )
        )
        expectTrue(
            ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                windowID: drawerWinID,
                ownerPID: ownPID,
                ownPID: ownPID,
                layer: 3,
                snappableSelfWindowIDs: [settingsWinID],
                allowSelfSnap: true,
                maxSelfSnapLayer: 101
            )
        )

        let ownSettingsEntry = ScreenshotSpatialIndex.WindowEntry(
            windowID: settingsWinID,
            rect: ScreenshotRect(x: 120, y: 120, width: 792, height: 588),
            processID: ownPID
        )
        let lowerBehindSettings = ScreenshotSpatialIndex.WindowEntry(
            windowID: 601,
            rect: ScreenshotRect(x: 400, y: 200, width: 800, height: 600),
            processID: 888
        )
        let indexWithOwnSettings = ScreenshotSpatialIndex(windows: [ownSettingsEntry, lowerBehindSettings])
        expectEqual(indexWithOwnSettings.window(atX: 300, y: 300)?.windowID, settingsWinID)
        expectEqual(indexWithOwnSettings.window(atX: 1050, y: 300)?.windowID, 601)
        expectTrue(indexWithOwnSettings.isOccluded(windowID: 601))

        // Mixed-DPI dual-monitor occluded window capture geometry (1920x1080@1x external + 1470x956@2x Retina):
        let external1080p = ScreenshotRect(x: 0, y: 0, width: 1920, height: 1080)
        let macbookRetina = ScreenshotRect(x: -1470, y: 0, width: 1470, height: 956)
        let mixedDisplays: [(frame: ScreenshotRect, backingScaleFactor: Double)] = [
            (external1080p, 1.0),
            (macbookRetina, 2.0)
        ]

        // Full-screen VS Code on external 1920x1080 touches x = 0 edge of Retina display:
        // must map ONLY to external display (0, 0, 1920, 1080) with 1.0x scale, never bleeding into 2x Retina.
        let fullScreenExternalWindow = ScreenshotRect(x: 0, y: 0, width: 1920, height: 1080)
        let extMapped = ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
            windowRect: fullScreenExternalWindow,
            displayRect: external1080p
        )
        expectEqual(extMapped?.localSourceRect, ScreenshotRect(x: 0, y: 0, width: 1920, height: 1080))
        expectEqual(extMapped?.globalAppKitRect, ScreenshotRect(x: 0, y: 0, width: 1920, height: 1080))
        expectTrue(
            ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
                windowRect: fullScreenExternalWindow,
                displayRect: macbookRetina
            ) == nil
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.dominantBackingScale(for: fullScreenExternalWindow, in: mixedDisplays),
            1.0
        )

        // Maximized window on 1080p external monitor slightly crossing 2pt onto left Retina monitor:
        // dominant scale stays 1.0x (largest overlap area), and sub-1pt slivers are ignored.
        let slightlyCrossing1px = ScreenshotRect(x: -0.5, y: 30, width: 1920, height: 1003)
        expectTrue(
            ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
                windowRect: slightlyCrossing1px,
                displayRect: macbookRetina
            ) == nil
        )
        let crossing2pt = ScreenshotRect(x: -2, y: 30, width: 1920, height: 1003)
        expectEqual(
            ScreenshotMultiDisplayGeometry.dominantBackingScale(for: crossing2pt, in: mixedDisplays),
            1.0
        )
        let crossingExtSlice = ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
            windowRect: crossing2pt,
            displayRect: external1080p
        )
        expectEqual(crossingExtSlice?.localSourceRect, ScreenshotRect(x: 0, y: 47, width: 1918, height: 1003))
        expectEqual(crossingExtSlice?.globalAppKitRect, ScreenshotRect(x: 0, y: 30, width: 1918, height: 1003))

        // Full-screen VS Code on MacBook Retina below 33pt notch menu bar (-1470, 0, 1470, 923):
        // display-local top-left Y is 956 - 923 = 33pt, scale is 2.0x.
        let fullScreenRetinaWindow = ScreenshotRect(x: -1470, y: 0, width: 1470, height: 923)
        let retinaMapped = ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
            windowRect: fullScreenRetinaWindow,
            displayRect: macbookRetina
        )
        expectEqual(retinaMapped?.localSourceRect, ScreenshotRect(x: 0, y: 33, width: 1470, height: 923))
        expectEqual(retinaMapped?.globalAppKitRect, ScreenshotRect(x: -1470, y: 0, width: 1470, height: 923))
        expectTrue(
            ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
                windowRect: fullScreenRetinaWindow,
                displayRect: external1080p
            ) == nil
        )
        expectEqual(
            ScreenshotMultiDisplayGeometry.dominantBackingScale(for: fullScreenRetinaWindow, in: mixedDisplays),
            2.0
        )
    }

    private static func screenRecordConcurrencyAllowsScreenshotAndExcludesRecordChrome() {
        // Active recording (countdown / recording / background exporting) never blocks screenshots or panels.
        for phase in [ScreenRecordOverlayPhase.countdown, .recording, .exporting] {
            expectFalse(
                ScreenRecordConcurrencyPolicy.blocksScreenshotStart(
                    screenshotPhaseIsBlocking: false,
                    hasScreenshotSavePanel: false,
                    hasRecordingSavePanel: false
                )
            )
            expectFalse(
                ScreenRecordConcurrencyPolicy.blocksGlobalPanelActions(
                    screenshotPhaseIsBlocking: false,
                    hasScreenshotSavePanel: false,
                    hasRecordingSavePanel: false
                )
            )
            expectFalse(
                ScreenRecordConcurrencyPolicy.canStartNewRecording(
                    recordingPhase: phase,
                    isLongImageSession: false,
                    isEditingPin: false
                )
            )
            expectTrue(
                ScreenRecordConcurrencyPolicy.isBusyForAutomaticUpdate(
                    screenshotActive: false,
                    recordingPhase: phase
                )
            )
        }

        // Idle recording allows starting a new recording (except long-image or pin-edit sessions).
        expectTrue(
            ScreenRecordConcurrencyPolicy.canStartNewRecording(
                recordingPhase: .idle,
                isLongImageSession: false,
                isEditingPin: false
            )
        )
        expectFalse(
            ScreenRecordConcurrencyPolicy.canStartNewRecording(
                recordingPhase: .idle,
                isLongImageSession: true,
                isEditingPin: false
            )
        )
        expectFalse(
            ScreenRecordConcurrencyPolicy.canStartNewRecording(
                recordingPhase: .idle,
                isLongImageSession: false,
                isEditingPin: true
            )
        )
        expectFalse(
            ScreenRecordConcurrencyPolicy.isBusyForAutomaticUpdate(
                screenshotActive: false,
                recordingPhase: .idle
            )
        )

        // Open save dialogs (from either screenshot or recording) or scrolling capture still block new starts.
        expectTrue(
            ScreenRecordConcurrencyPolicy.blocksScreenshotStart(
                screenshotPhaseIsBlocking: false,
                hasScreenshotSavePanel: false,
                hasRecordingSavePanel: true
            )
        )
        expectTrue(
            ScreenRecordConcurrencyPolicy.blocksGlobalPanelActions(
                screenshotPhaseIsBlocking: false,
                hasScreenshotSavePanel: false,
                hasRecordingSavePanel: true
            )
        )
        expectTrue(
            ScreenRecordConcurrencyPolicy.blocksScreenshotStart(
                screenshotPhaseIsBlocking: true,
                hasScreenshotSavePanel: false,
                hasRecordingSavePanel: false
            )
        )

        // Recording chrome windows stay excluded from window-snap candidates even with debug allowSelfSnap.
        let ownPID: Int32 = 900
        let recordHUDWinID: UInt32 = 701
        expectFalse(
            ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                windowID: recordHUDWinID,
                ownerPID: ownPID,
                ownPID: ownPID,
                layer: 25,
                snappableSelfWindowIDs: [recordHUDWinID],
                excludedWindowIDs: [recordHUDWinID],
                allowSelfSnap: true,
                maxSelfSnapLayer: 101
            )
        )
    }

    private static func nativeLiquidGlassPreferencePersistsAndFollowsOpacityPolicy() throws {
        // Default preference is enabled for macOS 26+ Liquid Glass users.
        let defaults = AppSettings()
        expectTrue(defaults.prefersNativeLiquidGlass)

        // Legacy payload missing prefersNativeLiquidGlass decodes as true.
        let legacyJSON = Data("{\"schemaVersion\":1,\"theme\":\"glassLight\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyJSON)
        expectTrue(decodedLegacy.prefersNativeLiquidGlass)
        expectTrue(decodedLegacy.domainSettings.prefersNativeLiquidGlass)

        // Explicit false round-trips through PersistentSettings and flags themeChanged.
        var classic = AppSettings(themeStyle: .glass, prefersNativeLiquidGlass: false)
        expectFalse(classic.prefersNativeLiquidGlass)
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: classic))
        let roundTripped = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectFalse(roundTripped.prefersNativeLiquidGlass)
        expectFalse(roundTripped.domainSettings.prefersNativeLiquidGlass)

        let nativeSettings = AppSettings(themeStyle: .glass, prefersNativeLiquidGlass: true)
        let change = AppSettingsChange(previous: nativeSettings, next: classic)
        expectTrue(change.themeChanged)
        classic.prefersNativeLiquidGlass = true
        expectFalse(AppSettingsChange(previous: nativeSettings, next: classic).themeChanged)

        // Activation policy requires macOS 26+ support, .glass style, preference enabled, and opacity < 100%.
        expectTrue(
            NativeLiquidGlassPolicy.isActive(
                style: .glass,
                prefersNativeLiquidGlass: true,
                surfaceOpacity: 0.78,
                supportsNativeLiquidGlass: true
            )
        )
        expectFalse(
            NativeLiquidGlassPolicy.isActive(
                style: .glass,
                prefersNativeLiquidGlass: false,
                surfaceOpacity: 0.78,
                supportsNativeLiquidGlass: true
            )
        )
        expectFalse(
            NativeLiquidGlassPolicy.isActive(
                style: .glass,
                prefersNativeLiquidGlass: true,
                surfaceOpacity: 0.78,
                supportsNativeLiquidGlass: false
            )
        )
        expectFalse(
            NativeLiquidGlassPolicy.isActive(
                style: .standard,
                prefersNativeLiquidGlass: true,
                surfaceOpacity: 0.78,
                supportsNativeLiquidGlass: true
            )
        )
        expectFalse(
            NativeLiquidGlassPolicy.isActive(
                style: .glass,
                prefersNativeLiquidGlass: true,
                surfaceOpacity: 1.0,
                supportsNativeLiquidGlass: true
            )
        )

        // Native Liquid Glass allows 0%–100% opacity and persists sub-50% values; turning native OFF clamps to >= 50%.
        var ultraClear = AppSettings(themeStyle: .glass, prefersNativeLiquidGlass: true)
        ultraClear.surfaceOpacity = 0.0
        expectEqual(ultraClear.surfaceOpacity, 0.0)
        let encodedClear = try JSONEncoder().encode(PersistentSettings(settings: ultraClear))
        let decodedClear = try JSONDecoder().decode(PersistentSettings.self, from: encodedClear).domainSettings
        expectEqual(decodedClear.surfaceOpacity, 0.0)
        expectEqual(decodedClear.effectiveSurfaceOpacity(supportsNativeLiquidGlass: true), 0.0)
        expectEqual(decodedClear.effectiveSurfaceOpacity(supportsNativeLiquidGlass: false), ThemeSurfaceOpacity.minimumOpacity)
        var toggledClassic = decodedClear
        toggledClassic.prefersNativeLiquidGlass = false
        expectEqual(toggledClassic.surfaceOpacity, ThemeSurfaceOpacity.minimumOpacity)

        // Opacity slider uses a single continuous .clear curve, fades glassViewAlpha at low opacity, and has no threshold jumps.
        let ga0 = NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: 0.0)
        let ga20 = NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: 0.20)
        let ga40 = NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: 0.40)
        expectTrue(ga0 >= 0.20 && ga0 < 0.25 && ga0 < ga20 && ga20 < ga40 && ga40 == 1.0)
        for layer in [NativeLiquidGlassLayer.panel, .card, .toolbar, .control] {
            for isDark in [false, true] {
                let zero = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.0, isDark: isDark, layer: layer)
                let untinted = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.15, isDark: isDark, layer: layer)
                let low = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.30, isDark: isDark, layer: layer)
                let mid = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.55, isDark: isDark, layer: layer)
                let def = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.78, isDark: isDark, layer: layer)
                let high = NativeLiquidGlassPolicy.tintAlpha(surfaceOpacity: 0.98, isDark: isDark, layer: layer)
                expectEqual(zero, 0.0)
                expectEqual(untinted, 0.0)
                expectTrue(low > 0 && low < mid && mid < def && def < high && high < 1.0)
            }
        }
        expectEqual(NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: 0.0, isDark: false), 0.0)
        expectEqual(NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: 0.15, isDark: false), 0.0)
        for isDark in [false, true] {
            let v30 = NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: 0.30, isDark: isDark)
            let v78 = NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let v98 = NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: 0.98, isDark: isDark)
            expectTrue(v30 > 0 && v30 < v78 && v78 > 0.28 && v78 < v98 && v98 < 1.0)

            let s0 = NativeLiquidGlassPolicy.sidebarVeilAlpha(surfaceOpacity: 0.0, isDark: isDark)
            let s78 = NativeLiquidGlassPolicy.sidebarVeilAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let s98 = NativeLiquidGlassPolicy.sidebarVeilAlpha(surfaceOpacity: 0.98, isDark: isDark)
            let canvas0 = NativeLiquidGlassPolicy.contentCanvasAlpha(surfaceOpacity: 0.0, isDark: isDark)
            let canvas50 = NativeLiquidGlassPolicy.contentCanvasAlpha(surfaceOpacity: 0.50, isDark: isDark)
            let canvas78 = NativeLiquidGlassPolicy.contentCanvasAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let canvas98 = NativeLiquidGlassPolicy.contentCanvasAlpha(surfaceOpacity: 0.98, isDark: isDark)
            expectEqual(s0, 0.0)
            expectTrue(s78 > 0.20 && s78 < s98)
            expectTrue(canvas0 < canvas50 && canvas50 < canvas78 && canvas78 >= 0.85 && canvas78 < canvas98)
            // Split-view invariant: translucent Liquid Glass sidebar stays markedly lighter than grounded content canvas.
            expectTrue(s78 + 0.45 < canvas78)

            let c0 = NativeLiquidGlassPolicy.innerCardFillAlpha(surfaceOpacity: 0.0, isDark: isDark)
            let c78 = NativeLiquidGlassPolicy.innerCardFillAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let c98 = NativeLiquidGlassPolicy.innerCardFillAlpha(surfaceOpacity: 0.98, isDark: isDark)
            expectTrue(c0 >= 0.025 && c0 <= 0.045 && c0 < c78 && c78 >= 0.65 && c78 < c98 && c98 < 1.0)

            let w0 = NativeLiquidGlassPolicy.recessedWellAlpha(surfaceOpacity: 0.0, isDark: isDark)
            let w78 = NativeLiquidGlassPolicy.recessedWellAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let w98 = NativeLiquidGlassPolicy.recessedWellAlpha(surfaceOpacity: 0.98, isDark: isDark)
            expectTrue(w0 > 0 && w0 < w78 && w78 >= 0.55 && w78 < w98 && w98 < 1.0)

            let u0 = NativeLiquidGlassPolicy.controlUnderlayAlpha(surfaceOpacity: 0.0, isDark: isDark)
            let u78 = NativeLiquidGlassPolicy.controlUnderlayAlpha(surfaceOpacity: 0.78, isDark: isDark)
            let u98 = NativeLiquidGlassPolicy.controlUnderlayAlpha(surfaceOpacity: 0.98, isDark: isDark)
            expectTrue(u0 > 0 && u0 < u78 && u78 >= 0.55 && u78 < u98 && u98 < 1.0)
        }
    }

    private static func wave1SqliteOcrIndexAndSettingsRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlusWave1Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let imagesDir = tempDir.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("legacy-v2.sqlite3")

        // Create a schema v2 database directly via SQLite3 C API to verify clean v2 -> v3 upgrade.
        var rawDB: OpaquePointer?
        expectEqual(sqlite3_open(dbURL.path, &rawDB), SQLITE_OK)
        let setupSQL = """
        PRAGMA user_version = 2;
        CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL);
        CREATE TABLE clipboard_records (
            id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT,
            image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL,
            created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0,
            image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '', favorited_at REAL
        );
        CREATE TABLE todos (id TEXT PRIMARY KEY, title TEXT NOT NULL, detail TEXT NOT NULL, is_completed INTEGER NOT NULL, category_path TEXT NOT NULL, external_link TEXT, priority TEXT NOT NULL, due_date REAL, source_record_id TEXT, created_at REAL NOT NULL);
        CREATE TABLE qr_codes (id TEXT PRIMARY KEY, content TEXT NOT NULL, image_path TEXT NOT NULL, source_record_id TEXT, created_at REAL NOT NULL);
        CREATE TABLE clipboard_groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, color_index INTEGER NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL);
        CREATE TABLE clipboard_group_members (group_id TEXT NOT NULL REFERENCES clipboard_groups(id) ON DELETE CASCADE, record_id TEXT NOT NULL REFERENCES clipboard_records(id) ON DELETE CASCADE, added_at REAL NOT NULL, PRIMARY KEY (group_id, record_id));
        """
        expectEqual(sqlite3_exec(rawDB, setupSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        let store = SQLiteDatabaseStore(databaseURL: dbURL, imageDirectory: imagesDir)
        try store.open()
        defer { store.close() }

        let png = try QRCodeImageGenerator.pngData(for: "ocr-test-seed")
        let imageFile = imagesDir.appendingPathComponent("img1.png")
        try png.write(to: imageFile)

        let now = Date()
        let imageRecord = ClipboardRecord(
            kind: .image,
            preview: "Screenshot 100x100",
            imagePath: imageFile.path,
            contentHash: "hash-img-1",
            createdAt: now
        )
        _ = try store.upsertRecordReturningResult(imageRecord, limits: .default)
        let unindexed = try store.fetchUnindexedImageRecords(limit: 10)
        expectEqual(unindexed.count, 1)
        expectEqual(unindexed.first?.id, imageRecord.id)

        let indexedAt = now.addingTimeInterval(60)
        try store.updateImageOCRText(id: imageRecord.id, ocrText: "Deployment Token Error 503", indexedAt: indexedAt)
        expectEqual(try store.fetchUnindexedImageRecords(limit: 10).count, 0)

        let loaded = try store.fetchRecord(id: imageRecord.id)
        expectEqual(loaded?.ocrText, "Deployment Token Error 503")

        // Image OCR text must be searchable without inflating textBytes budget.
        let searchPage = try store.fetchHistoryPage(HistoryQuery(query: "Error 503"))
        expectEqual(searchPage.records.map(\.id), [imageRecord.id])
        let usage = try store.fetchUsage()
        expectEqual(usage.textBytes, 0)

        // FuzzySearch in-memory parity for JSON fallback.
        let memHit = FuzzySearch.filter([loaded!], query: "Token")
        expectEqual(memHit.map(\.id), [imageRecord.id])

        // Re-upserting duplicate image preserves existing OCR index when incoming is nil.
        let duplicate = ClipboardRecord(
            kind: .image,
            preview: "Screenshot 100x100",
            imagePath: imageFile.path,
            contentHash: "hash-img-1",
            createdAt: now.addingTimeInterval(120)
        )
        let dedupResult = try store.upsertRecordReturningResult(duplicate, limits: .default)
        expectEqual(dedupResult.record.id, imageRecord.id)
        expectEqual(dedupResult.record.ocrText, "Deployment Token Error 503")

        // Settings round-trip preserves schemaVersion = 1 and safe legacy defaults.
        let legacyJSON = Data(#"{"schemaVersion":1}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistentSettings.self, from: legacyJSON).domainSettings
        // 图片 OCR 默认关闭：老用户升级后不会自动在后台识别全部历史图片。
        expectFalse(decodedLegacy.indexClipboardImagesWithOCR)
        expectFalse(AppSettings().indexClipboardImagesWithOCR)
        expectEqual(decodedLegacy.pasteQueueNextHotKey, .unset)

        var custom = AppSettings()
        custom.indexClipboardImagesWithOCR = true
        custom.pasteQueueNextHotKey = HotKey(keyCode: 9, modifierFlags: 0x0018_0000)
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: custom))
        let roundTripped = try JSONDecoder().decode(PersistentSettings.self, from: encoded)
        expectEqual(roundTripped.schemaVersion, 1)
        expectTrue(roundTripped.domainSettings.indexClipboardImagesWithOCR)
        expectEqual(roundTripped.domainSettings.pasteQueueNextHotKey, custom.pasteQueueNextHotKey)
        expectTrue(AppSettingsChange(previous: AppSettings(), next: custom).hotKeysChanged)
    }

    private static func ocrColumnsKeepSchemaVersionReadableByOlderBuilds() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlusSchemaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let imagesDir = tempDir.appendingPathComponent("Images", isDirectory: true)
        let dbURL = tempDir.appendingPathComponent("schema.sqlite3")

        func userVersion() -> Int32 {
            var db: OpaquePointer?
            guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return -1 }
            defer { sqlite3_close(db) }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK else { return -1 }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { return -1 }
            return sqlite3_column_int(statement, 0)
        }
        func setUserVersion(_ value: Int) {
            var db: OpaquePointer?
            guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return }
            sqlite3_exec(db, "PRAGMA user_version = \(value)", nil, nil, nil)
            sqlite3_close(db)
        }
        func openAndClose() throws {
            let store = SQLiteDatabaseStore(databaseURL: dbURL, imageDirectory: imagesDir)
            try store.open()
            store.close()
        }

        // 新增的 OCR 列可空、只增不改，不升版本号，0.26.2 及更早的版本仍能打开同一个库。
        try openAndClose()
        expectEqual(userVersion(), 2)

        // 未发布的开发版写过 3：能打开，并写回 2。
        setUserVersion(3)
        try openAndClose()
        expectEqual(userVersion(), 2)

        // 真正更新的版本仍然拒绝打开。
        setUserVersion(4)
        var rejected = false
        do { try openAndClose() } catch { rejected = true }
        expectTrue(rejected)
    }

    private static func plainTextPasteAndStripFormatting() throws {
        // 1. Positive stripFormatting cases: Markdown, HTML, entities, invisible chars, NBSP.
        let md = """
        # Title ##
        > **Bold** and *italic* and ***both*** and ~~strike~~
        - [x] Done task
        - Bullet item
        1. Ordered kept

        [PastePlus](https://akang.store) ![logo](https://akang.store/a.png)

        | Col A | Col B |
        | --- | :---: |
        | **1** | `x_y` |

        ```swift
        let kept = "**not stripped**"
        ```
        """
        let strippedMD = ClipboardTextTransforms.apply(.stripFormatting, to: md)?.output
        expectEqual(
            strippedMD,
            """
            Title
            Bold and italic and both and strike
            Done task
            Bullet item
            1. Ordered kept

            PastePlus logo

            Col A  Col B
            1  x_y

            let kept = "**not stripped**"
            """
        )

        let html = "<style>.x{color:red}</style><script>alert(1)</script><div><h1>Hi</h1><p>A&nbsp;&amp;&nbsp;&lt;B&gt;</p><br/><span>Tail</span></div>"
        let strippedHTML = ClipboardTextTransforms.apply(.stripFormatting, to: html)?.output
        expectEqual(strippedHTML, "Hi\nA & <B>\n\nTail")

        let invisibles = "\u{FEFF}Hello\u{200B}\u{00A0}World\u{00AD}!\u{200E}\u{200F}\u{2060}\u{202F}OK"
        expectEqual(ClipboardTextTransforms.apply(.stripFormatting, to: invisibles)?.output, "Hello World! OK")

        // 2. Negative / false-positive guards.
        let untouched: [String] = [
            "Plain single line",
            "Line 1\r\nLine 2\r\nLine 3",
            "a * b + c * d",
            "def __init__(self):",
            "my_var_name",
            "List<String>",
            "if a < b && c > d",
            "#FF8644",
            "#PastePlus",
            "https://example.com/a?b=1&c=2",
            "Family 👨‍👩‍👧‍👦 intact",
            "1. Keep ordered item",
            "全角　空格保留"
        ]
        for sample in untouched {
            expectEqual(ClipboardTextTransforms.apply(.stripFormatting, to: sample), nil, "Should not strip: \(sample)")
        }

        // 3. Formatting badge state logic.
        let now = Date()
        let plainRec = try ClipboardRecordFactory.record(from: .text("plain text", hasRichText: false), now: now)
        expectEqual(ClipboardTextFormattingState.state(for: plainRec), .none)

        let richRec = try ClipboardRecordFactory.record(from: .text("plain text", hasRichText: true), now: now)
        expectEqual(ClipboardTextFormattingState.state(for: richRec), .richSource)

        let markupRec = try ClipboardRecordFactory.record(from: .text("**bold**", hasRichText: false), now: now)
        expectEqual(ClipboardTextFormattingState.state(for: markupRec), .markup(alsoRichSource: false))

        let bothRec = try ClipboardRecordFactory.record(from: .text("**bold**", hasRichText: true), now: now)
        expectEqual(ClipboardTextFormattingState.state(for: bothRec), .markup(alsoRichSource: true))

        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(ClipboardTextFormattingState.richSource.badgeTitle, "已去样式")
            expectEqual(ClipboardTextFormattingState.markup(alsoRichSource: false).badgeTitle, "含格式")
            expectTrue(ClipboardTextFormattingState.markup(alsoRichSource: false).tooltip.contains("⇧↩"))
            expectTrue(ClipboardTextFormattingState.markup(alsoRichSource: false).tooltip.contains("Shift+双击"))
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(ClipboardTextFormattingState.richSource.badgeTitle, "Cleaned")
            expectEqual(ClipboardTextFormattingState.markup(alsoRichSource: true).badgeTitle, "Markup")
            expectTrue(ClipboardTextFormattingState.markup(alsoRichSource: true).tooltip.contains("⇧↩"))
            expectTrue(ClipboardTextFormattingState.markup(alsoRichSource: true).tooltip.contains("Shift+double-click"))
        }

        let colorRec = try ClipboardRecordFactory.record(from: .text("#FF8644", hasRichText: true), now: now)
        expectEqual(ClipboardTextFormattingState.state(for: colorRec), .none)

        let fileRec = ClipboardRecord.fixture(kind: .file, preview: "a.txt", text: "/tmp/a.txt", createdAt: now, hasRichText: true)
        expectEqual(ClipboardTextFormattingState.state(for: fileRec), .none)

        // 4. SQLite persistence, legacy upgrade without has_rich_text column, and upsert dedup.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlusRichTextTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let dbURL = tempDir.appendingPathComponent("legacy.sqlite3")
        let imagesDir = tempDir.appendingPathComponent("Images", isDirectory: true)
        do {
            var db: OpaquePointer?
            expectEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
            let createLegacySQL = """
            CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL);
            CREATE TABLE clipboard_records (id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT, image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL, created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0, image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '', favorited_at REAL, ocr_text TEXT, ocr_indexed_at REAL);
            PRAGMA user_version = 2;
            """
            expectEqual(sqlite3_exec(db, createLegacySQL, nil, nil, nil), SQLITE_OK)
            sqlite3_close(db)
        }
        let store = SQLiteDatabaseStore(databaseURL: dbURL, imageDirectory: imagesDir)
        try store.open()
        defer { store.close() }

        let savedRich = try store.upsertRecordReturningResult(richRec, limits: .default).record
        expectTrue(savedRich.hasRichText)
        expectTrue(try store.fetchRecord(id: savedRich.id)?.hasRichText == true)

        // Re-copying the same text as plain updates has_rich_text to false on the deduped row.
        let plainDup = try ClipboardRecordFactory.record(from: .text("plain text", hasRichText: false), now: now.addingTimeInterval(60))
        let dedupPlain = try store.upsertRecordReturningResult(plainDup, limits: .default).record
        expectEqual(dedupPlain.id, savedRich.id)
        expectFalse(dedupPlain.hasRichText)
        expectFalse(try store.fetchRecord(id: savedRich.id)?.hasRichText == true)

        // Verify schema user_version remained 2.
        do {
            var db: OpaquePointer?
            expectEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            var stmt: OpaquePointer?
            expectEqual(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            expectEqual(sqlite3_step(stmt), SQLITE_ROW)
            expectEqual(sqlite3_column_int(stmt, 0), 2)
        }

        // 5. Settings & HotKeyAssignmentPolicy for pastePlainTextHotKey.
        let legacySettings = try JSONDecoder().decode(PersistentSettings.self, from: Data(#"{"schemaVersion":1}"#.utf8)).domainSettings
        expectEqual(legacySettings.pastePlainTextHotKey, .unset)
        expectEqual(AppSettings().pastePlainTextHotKey, .unset)

        let plainHotKey = HotKey(keyCode: 9, modifierFlags: 0x001C_0000)
        var settings = AppSettings()
        settings.pastePlainTextHotKey = plainHotKey
        let encodedSettings = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decodedSettings = try JSONDecoder().decode(PersistentSettings.self, from: encodedSettings).domainSettings
        expectEqual(decodedSettings.pastePlainTextHotKey, plainHotKey)
        expectTrue(AppSettingsChange(previous: AppSettings(), next: settings).hotKeysChanged)

        let assigned = HotKeyAssignmentPolicy.assign(plainHotKey, to: .pastePlainText, in: HotKeyAssignmentSet.from(settings: AppSettings()))
        expectEqual(assigned.set.pastePlainText, plainHotKey)
        let stolen = HotKeyAssignmentPolicy.assign(plainHotKey, to: .pasteQueueNext, in: assigned.set)
        expectEqual(stolen.set.pastePlainText, .unset)
        expectEqual(stolen.set.pasteQueueNext, plainHotKey)
        expectTrue(stolen.cleared.contains(.pastePlainText))
    }

    private static func openSettingsShortcutDefaultsPersistsAndResolvesConflicts() throws {
        // 默认未分配；旧配置缺少该字段，或内容损坏时同样回到未分配。
        expectEqual(AppSettings().openSettingsHotKey, .unset)
        for json in [#"{"schemaVersion":1}"#, #"{"schemaVersion":1,"openSettingsHotKey":"broken"}"#] {
            let loaded = try JSONDecoder().decode(PersistentSettings.self, from: Data(json.utf8)).domainSettings
            expectEqual(loaded.openSettingsHotKey, .unset)
        }

        // 设置后随配置保存，并触发重新注册。
        let shortcut = HotKey(keyCode: 43, modifierFlags: 0x0018_0000)
        var settings = AppSettings()
        settings.openSettingsHotKey = shortcut
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(decoded.openSettingsHotKey, shortcut)
        expectTrue(AppSettingsChange(previous: AppSettings(), next: settings).hotKeysChanged)
        expectEqual(HotKeyAssignmentSet.from(settings: settings).openSettings, shortcut)
        expectEqual(HotKeySlot.openSettings.scope, .global)

        // 冲突规则与其他快捷键一致：后设置的生效，截图快捷键不会被替换。
        let defaults = HotKeyAssignmentSet.from(settings: AppSettings())
        let taken = HotKeyAssignmentPolicy.assign(defaults.todo, to: .openSettings, in: defaults)
        expectEqual(taken.set.openSettings, defaults.todo)
        expectEqual(taken.set.todo, .unset)
        expectEqual(taken.cleared, [.todo])
        let blocked = HotKeyAssignmentPolicy.assign(defaults.screenshot, to: .openSettings, in: defaults)
        expectTrue(blocked.rejected)
        expectEqual(blocked.set.openSettings, .unset)

        // 配置里出现重复组合时，保留原有功能的快捷键。
        var duplicated = defaults
        duplicated.openSettings = defaults.history
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(duplicated)
        expectEqual(sanitized.set.history, defaults.history)
        expectEqual(sanitized.set.openSettings, .unset)
        expectEqual(sanitized.cleared, [.openSettings])
    }

    private static func wave1TextTransformsAndPasteQueue() {
        let dirtyURL = "https://example.com/post?id=42&utm_source=x&fbclid=abc123&spm=1.2#sec"
        let cleaned = ClipboardTextTransforms.apply(.cleanTrackingURL, to: dirtyURL)
        expectEqual(cleaned?.output, "https://example.com/post?id=42#sec")
        // 其余参数保持原始编码：%2B 不能变成 +（服务器会当成空格）。
        expectEqual(
            ClipboardTextTransforms.apply(.cleanTrackingURL, to: "https://example.com/s?q=c%2B%2B&utm_medium=y")?.output,
            "https://example.com/s?q=c%2B%2B"
        )

        let secretInput = "Authorization: Bearer abcdef123456\napi_key=sk-proj1234567890abcdef"
        let redacted = ClipboardTextTransforms.apply(.redactSecrets, to: secretInput)
        expectTrue(redacted?.output.contains("<REDACTED>") == true)
        expectFalse(redacted?.output.contains("abcdef123456") == true)
        expectFalse(redacted?.output.contains("sk-proj1234567890abcdef") == true)

        let tsOut = ClipboardTextTransforms.apply(.convertTimestamp, to: "1700000000")
        expectTrue(tsOut?.output.contains("2023-11-14T22:13:20Z") == true)
        let isoOut = ClipboardTextTransforms.apply(.convertTimestamp, to: "2023-11-14T22:13:20Z")
        expectEqual(isoOut?.output, "1700000000")

        let compactJSON = #"{"b":1,"a":[2,3]}"#
        let pretty = ClipboardTextTransforms.apply(.formatJSON, to: compactJSON)
        expectTrue(pretty?.output.contains("\n") == true)
        let minified = ClipboardTextTransforms.apply(.minifyJSON, to: pretty?.output ?? "")
        expectEqual(minified?.output, #"{"a":[2,3],"b":1}"#)

        let wrapped = "第一行被截断\n第二行继续\n\nNew paragraph\nhere."
        let joined = ClipboardTextTransforms.apply(.joinLines, to: wrapped)
        expectEqual(joined?.output, "第一行被截断第二行继续\n\nNew paragraph here.")

        let r1 = ClipboardRecord.fixture(kind: .text, preview: "one", text: "one", createdAt: Date(timeIntervalSince1970: 1))
        let r2 = ClipboardRecord.fixture(kind: .text, preview: "two", text: "two", createdAt: Date(timeIntervalSince1970: 2))
        let r3 = ClipboardRecord.fixture(kind: .text, preview: "three", text: "three", createdAt: Date(timeIntervalSince1970: 3))
        var queue = PasteQueueState()
        queue.enqueue([r1, r2, r3], order: .fifo)
        expectTrue(queue.isActive)
        expectEqual(queue.currentRecord?.id, r1.id)
        expectEqual(queue.advance()?.id, r1.id)
        expectEqual(queue.remainingCount, 2)
        queue.toggleOrder()
        expectEqual(queue.order, .lifo)
        expectEqual(queue.currentRecord?.id, r3.id)
        // 切换顺序不重置进度：仍是「2 / 3」。
        expectEqual(queue.currentPositionOneBased, 2)
        expectEqual(queue.totalCount, 3)
        expectEqual(queue.advance()?.id, r3.id)
        expectEqual(queue.advance()?.id, r2.id)
        expectFalse(queue.isActive)

        // 右键菜单不为超大文本试跑处理，避免主线程卡顿。
        let hugeJSON = "[" + String(repeating: "1,", count: ClipboardTextTransforms.maximumMenuSourceBytes / 2) + "1]"
        let hugeRecord = ClipboardRecord(kind: .text, preview: "[", text: hugeJSON, contentHash: "huge-json", createdAt: Date())
        expectTrue(ClipboardTextTransforms.availableTransforms(for: hugeRecord).isEmpty)
        expectTrue(ClipboardTextTransforms.apply(.minifyJSON, to: hugeJSON) != nil || ClipboardTextTransforms.apply(.formatJSON, to: hugeJSON) != nil)
        let smallRecord = ClipboardRecord(kind: .text, preview: "[", text: "[1, 2]", contentHash: "small-json", createdAt: Date())
        expectTrue(ClipboardTextTransforms.availableTransforms(for: smallRecord).contains(.formatJSON))
    }

    @MainActor
    private static func wave2AgentEcosystemAndWireProtocol() async throws {
        // 1. AgentRegistry & path reference formatting
        let customAgent = AgentDescriptor(
            id: "custom-coder",
            displayName: "Custom Coder",
            cliCommandNames: ["coder"],
            capabilities: [.acceptsCLIPathReference],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: false,
            isEnabled: true
        )
        let disabledOverride = AgentDescriptor(
            id: "claude-desktop",
            displayName: "Should Not Override",
            isBuiltIn: false,
            isEnabled: false
        )
        let merged = AgentRegistry.mergedDescriptors(custom: [customAgent, disabledOverride])
        expectTrue(merged.contains(where: { $0.id == "custom-coder" }))
        expectEqual(AgentRegistry.descriptor(id: "claude-desktop", custom: [disabledOverride])?.displayName, "Claude")
        expectEqual(AgentPathReferenceStyle.atPrefix.format(path: "/tmp/a b.png"), "@\"/tmp/a b.png\" ")
        expectEqual(AgentPathReferenceStyle.markdownImage.format(path: "/tmp/shot.png"), "![image](/tmp/shot.png)")

        // 2. ModelEndpointPolicy
        switch ModelEndpointPolicy.normalizeEndpoint("http://api.example.com/v1") {
        case .failure(.insecureScheme):
            break
        default:
            expectTrue(false, "Expected insecure remote URL rejection")
        }
        switch ModelEndpointPolicy.normalizeEndpoint("http://127.0.0.1:11434/v1") {
        case .success(let url):
            expectEqual(url.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
        case .failure:
            expectTrue(false, "Expected loopback HTTP endpoint to succeed")
        }
        expectEqual(
            ModelEndpointPolicy.deriveModelsURL(from: "https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        let modelsPayload = Data(#"{"data":[{"id":"gpt-4.1-mini"},{"id":"deepseek-chat"}]}"#.utf8)
        expectEqual(ModelEndpointPolicy.parseModelIdentifiers(from: modelsPayload), ["deepseek-chat", "gpt-4.1-mini"])

        // 3. PersistentSettings Wave 2 + QuickAction.sendToPreferredAgent round-trip
        var settings = AppSettings()
        settings.preferredOutboundAgentID = "codex-cli"
        settings.agentImageMaxPixelEdge = 9000 // clamps to 4096
        settings.enableAgentCLI = true
        settings.customAgentDescriptors = [customAgent]
        settings.agentEndpoints = [
            ModelEndpointConfiguration(
                id: "ep1",
                name: "Local Ollama",
                baseURL: "http://127.0.0.1:11434/v1",
                modelIdentifier: "qwen2.5:7b"
            )
        ]
        settings.activeAgentProviderID = "ep1"
        settings.sendImageToAgent = false
        settings.hasAcceptedRemoteAgentPrivacyNotice = true
        settings.quickActions = [
            QuickActionBinding(action: .sendToPreferredAgent, source: .image, position: 1, hotKey: .unset)
        ]
        let encoded = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decoded = try JSONDecoder().decode(PersistentSettings.self, from: encoded).domainSettings
        expectEqual(decoded.preferredOutboundAgentID, "codex-cli")
        expectEqual(decoded.agentImageMaxPixelEdge, 4096)
        expectTrue(decoded.enableAgentCLI)
        expectEqual(decoded.customAgentDescriptors.count, 1)
        expectEqual(decoded.agentEndpoints.first?.modelIdentifier, "qwen2.5:7b")
        expectEqual(decoded.activeAgentProviderID, "ep1")
        expectFalse(decoded.sendImageToAgent)
        expectTrue(decoded.hasAcceptedRemoteAgentPrivacyNotice)
        expectEqual(decoded.quickActions.first?.action, .sendToPreferredAgent)

        // 4. PastePlusAgentWire socket fallback + MCP dispatcher round-trip
        let resolvedDefault = AgentWireSocketPath.resolve(environment: [:])
        expectTrue(resolvedDefault.path.utf8.count < AgentWireConstants.maxUnixSocketPathBytes)

        final class MockSurface: AgentActionSurface {
            let surfaceID = "mock.canvas"
            let surfaceInstructions = "Annotate mock scene."
            let toolDefinitions = [
                AgentToolDefinition(
                    name: "add_box",
                    summary: "Draw box",
                    inputJSONSchema: "{\"type\":\"object\"}",
                    isReadOnly: false
                )
            ]
            var calls = 0
            func currentSceneContext() -> AgentSceneContext {
                AgentSceneContext(surfaceID: surfaceID, imageSize: [100, 100])
            }
            func invoke(tool: String, argumentsJSON: String) async throws -> AgentToolOutput {
                calls += 1
                return AgentToolOutput(text: "ok:\(tool)", didMutate: true)
            }
        }

        struct StubMCPDispatcher: MCPToolDispatching {
            let surface: MockSurface
            func listTools() async throws -> [AgentMCPToolDescriptor] {
                [AgentMCPToolDescriptor(name: "pasteplus_status", description: "Status", inputSchema: .object(["type": .string("object")]))]
            }
            func callTool(name: String, arguments: [String: AgentWireJSON]) async throws -> AgentMCPToolResult {
                if name == "boom" { throw NSError(domain: "test", code: 9, userInfo: [NSLocalizedDescriptionKey: "boom"]) }
                return .text("ran:\(name)")
            }
        }

        let mockSurface = MockSurface()
        let out = try await mockSurface.invoke(tool: "add_box", argumentsJSON: "{}")
        expectTrue(out.didMutate)
        expectEqual(mockSurface.calls, 1)

        let server = AgentMCPServer(dispatcher: StubMCPDispatcher(surface: mockSurface), serverName: "PastePlus", serverVersion: "1.0.0")
        let initResp = await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#)
        expectTrue(initResp?.contains("2025-11-25") == true)
        let toolsResp = await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#)
        expectTrue(toolsResp?.contains("pasteplus_status") == true)
        let errResp = await server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"boom","arguments":{}}}"#)
        expectTrue(errResp?.contains("\"isError\":true") == true)
    }

    @MainActor
    private static func wave3BackdropPrivacyStructuredOcrAndTranslation() throws {
        // 1. ScreenshotStyle backdrop & window chrome backward compatibility + round-trip
        let defaultStyle = ScreenshotStyle.default
        expectEqual(defaultStyle.backdropPreset, .none)
        expectEqual(defaultStyle.windowChrome, .none)

        let legacyStyleJSON = Data(#"{"cornerRadius":12,"shadowEnabled":true,"contentPadding":24}"#.utf8)
        let decodedLegacyStyle = try JSONDecoder().decode(ScreenshotStyle.self, from: legacyStyleJSON)
        expectEqual(decodedLegacyStyle.backdropPreset, .none)
        expectEqual(decodedLegacyStyle.windowChrome, .none)
        expectEqual(decodedLegacyStyle.cornerRadius, 12)

        var styled = ScreenshotStyle.default
        styled.backdropPreset = .arcticAurora
        styled.windowChrome = .macosDark
        let styleData = try JSONEncoder().encode(styled)
        let decodedStyled = try JSONDecoder().decode(ScreenshotStyle.self, from: styleData)
        expectEqual(decodedStyled.backdropPreset, .arcticAurora)
        expectEqual(decodedStyled.windowChrome, .macosDark)

        // 2. AppSettings screenshotTranslationProviderID round-trip
        var settings = AppSettings()
        settings.screenshotTranslationProviderID = "ep-deepseek"
        let encodedSettings = try JSONEncoder().encode(PersistentSettings(settings: settings))
        let decodedSettings = try JSONDecoder().decode(PersistentSettings.self, from: encodedSettings).domainSettings
        expectEqual(decodedSettings.screenshotTranslationProviderID, "ep-deepseek")

        // 4. StructuredOCRFormatter tables + clean code
        let tableBlocks = [
            StructuredOCRBlock(text: "Name", x: 0.05, y: 0.10, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "Role", x: 0.35, y: 0.10, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "Region", x: 0.70, y: 0.10, width: 0.14, height: 0.03),
            StructuredOCRBlock(text: "Kai", x: 0.05, y: 0.16, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "Tokyo", x: 0.70, y: 0.16, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "Lin", x: 0.05, y: 0.22, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "Ops", x: 0.35, y: 0.22, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "Seoul", x: 0.70, y: 0.22, width: 0.12, height: 0.03)
        ]
        expectTrue(StructuredOCRFormatter.looksLikeTable(tableBlocks))
        let md = StructuredOCRFormatter.formatTable(tableBlocks, format: .markdown)
        expectTrue(md.contains("| Name | Role | Region |"))
        expectTrue(md.contains("| Kai |  | Tokyo |"))
        let tsv = StructuredOCRFormatter.formatTable(tableBlocks, format: .tsv)
        expectTrue(tsv.contains("Kai\t\tTokyo"))

        let codeBlocks = [
            StructuredOCRBlock(text: "10", x: 0.04, y: 0.10, width: 0.03, height: 0.03),
            StructuredOCRBlock(text: "func greet() {", x: 0.12, y: 0.10, width: 0.30, height: 0.03),
            StructuredOCRBlock(text: "11", x: 0.04, y: 0.15, width: 0.03, height: 0.03),
            StructuredOCRBlock(text: "return 42", x: 0.18, y: 0.15, width: 0.22, height: 0.03),
            StructuredOCRBlock(text: "12", x: 0.04, y: 0.20, width: 0.03, height: 0.03),
            StructuredOCRBlock(text: "}", x: 0.12, y: 0.20, width: 0.04, height: 0.03)
        ]
        let cleanCode = StructuredOCRFormatter.formatCode(codeBlocks)
        expectFalse(cleanCode.contains("10"))
        expectTrue(cleanCode.hasPrefix("func greet() {"))
        expectTrue(cleanCode.contains("\n  return 42\n}") || cleanCode.contains("\n    return 42\n}"))
    }

    private static func wave4LongImagePagePlanner() {
        // 1. Short image within single-page threshold stays intact as 1 slice
        let shortSlices = LongImagePagePlanner.planPages(
            imageWidth: 900,
            imageHeight: 1300,
            rowEnergies: [Double](repeating: 0.4, count: 1300),
            aspect: .threeByFour
        )
        expectEqual(shortSlices, [LongImagePageSlice(index: 0, startY: 0, height: 1300)])

        // 2. Synthetic long image with alternating text bands (high energy) and whitespace gaps (0 energy)
        let width = 600
        let height = 2400
        let targetH = LongImagePageAspectRatio.threeByFour.heightForWidth(width) // 800
        expectEqual(targetH, 800)

        var rowEnergies = [Double](repeating: 0.85, count: height)
        // Whitespace valleys placed deliberately slightly off nominal cuts (760..790 and 1510..1545)
        for y in 760...790 { rowEnergies[y] = 0.0 }
        for y in 1510...1545 { rowEnergies[y] = 0.0 }

        let planned = LongImagePagePlanner.planPages(
            imageWidth: width,
            imageHeight: height,
            rowEnergies: rowEnergies,
            aspect: .threeByFour
        )
        expectTrue(planned.count >= 3, "expected at least 3 pages for 2400px tall image at 600px width")
        expectEqual(planned.first?.startY, 0)
        expectEqual(planned.last?.endY, height)
        for idx in 1..<planned.count {
            expectEqual(planned[idx].startY, planned[idx - 1].endY)
        }
        // Every cut boundary (except 0 and height) should land inside one of the zero-energy valleys
        expectTrue((760...790).contains(planned[0].endY), "first cut \(planned[0].endY) should snap into whitespace valley 760..790")
        expectTrue((1510...1545).contains(planned[1].endY), "second cut \(planned[1].endY) should snap into whitespace valley 1510..1545")

        // 3. Pixel buffer energy profile distinguishes alternating stripes from flat background
        let testW = 32
        let testH = 120
        let bytesPerRow = testW * 4
        var rgba = [UInt8](repeating: 255, count: testH * bytesPerRow)
        for y in 20..<40 {
            for x in 0..<testW where (x + y) % 2 == 0 {
                let idx = y * bytesPerRow + x * 4
                rgba[idx] = 20
                rgba[idx + 1] = 20
                rgba[idx + 2] = 20
            }
        }
        let energies = rgba.withUnsafeBufferPointer { buf in
            LongImagePagePlanner.computeRowEnergyProfile(
                pixels: buf,
                width: testW,
                height: testH,
                bytesPerRow: bytesPerRow
            )
        }
        expectEqual(energies.count, testH)
        expectTrue(energies[30] > 0.5, "high-contrast text-like band should yield high row energy")
        expectEqual(energies[5], 0.0, "flat whitespace row should have zero energy")
        expectEqual(energies[80], 0.0, "flat whitespace row below band should have zero energy")
    }

    private static func wave2To4AuditRegressions() throws {
        // 1. StructuredOCRFormatter: CSV RFC 4180 quoting, multiline expansion, and NaN/Infinity safety
        let csvBlocks = [
            StructuredOCRBlock(text: "Name", x: 0.10, y: 0.10, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "Notes", x: 0.40, y: 0.10, width: 0.16, height: 0.03),
            StructuredOCRBlock(text: "City", x: 0.72, y: 0.10, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "Alice, Jr.", x: 0.10, y: 0.16, width: 0.16, height: 0.03),
            StructuredOCRBlock(text: "Says \"Hi\"", x: 0.40, y: 0.16, width: 0.16, height: 0.03),
            StructuredOCRBlock(text: "Tokyo", x: 0.72, y: 0.16, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "Bob\nCarol", x: 0.10, y: 0.22, width: 0.12, height: 0.06),
            StructuredOCRBlock(text: "A, B", x: 0.40, y: 0.22, width: 0.12, height: 0.03),
            StructuredOCRBlock(text: "NYC", x: 0.72, y: 0.22, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "NaNCell", x: .nan, y: 0.16, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "InfCell", x: 0.40, y: .infinity, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "ValidAfterInf", x: 0.40, y: 0.25, width: .infinity, height: .nan)
        ]
        let csv = StructuredOCRFormatter.formatTable(csvBlocks, format: .csv)
        expectTrue(csv.contains("\"Alice, Jr.\""), "CSV should quote cells containing commas")
        expectTrue(csv.contains("\"Says \"\"Hi\"\"\""), "CSV should escape embedded double quotes per RFC 4180")
        expectTrue(csv.contains("\"A, B\""), "CSV should quote comma cell alongside multiline expansion")
        expectFalse(csv.contains("NaNCell"), "NaN x coordinate block should be filtered")
        expectFalse(csv.contains("InfCell"), "Infinity y coordinate block should be filtered")
        expectTrue(csv.contains("ValidAfterInf"), "Finite x/y with non-finite width/height should survive with clamped 0 size")

        let clusteredWithNonFinite = StructuredOCRFormatter.clusterRows([
            StructuredOCRBlock(text: "Bad", x: .nan, y: 0.1, width: 0.1, height: 0.03),
            StructuredOCRBlock(text: "Good", x: 0.1, y: 0.1, width: .infinity, height: .nan)
        ])
        expectEqual(clusteredWithNonFinite.count, 1)
        expectEqual(clusteredWithNonFinite[0].map(\.text), ["Good"])
        expectEqual(clusteredWithNonFinite[0][0].width, 0)
        expectEqual(clusteredWithNonFinite[0][0].height, 0)

        let codeWithExtremeCoords = StructuredOCRFormatter.formatCode([
            StructuredOCRBlock(text: "let a = 1", x: 0.10, y: 0.10, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "let b = 2", x: 1e6, y: 0.15, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "let c = 3", x: 0.10, y: 0.20, width: 0.10, height: 0.03),
            StructuredOCRBlock(text: "bad", x: .nan, y: 0.25, width: 0.10, height: 0.03)
        ])
        expectTrue(codeWithExtremeCoords.contains("let b = 2"))
        expectFalse(codeWithExtremeCoords.contains("bad"))

        // 2. LongImagePagePlanner: empty/mismatched rowEnergies, non-finite params, stride bounds, ultra-tall images
        let emptyEnergySlices = LongImagePagePlanner.planPages(
            imageWidth: 600,
            imageHeight: 2400,
            rowEnergies: [],
            aspect: .threeByFour
        )
        expectTrue(emptyEnergySlices.count >= 3)
        expectEqual(emptyEnergySlices.first?.startY, 0)
        expectEqual(emptyEnergySlices.last?.endY, 2400)

        let mismatchedEnergySlices = LongImagePagePlanner.planPages(
            imageWidth: 600,
            imageHeight: 2400,
            rowEnergies: [0.2, 0.8],
            aspect: .threeByFour,
            searchWindowFraction: .nan,
            minimumSliceHeightFraction: .infinity
        )
        expectTrue(mismatchedEnergySlices.count >= 3)
        expectEqual(mismatchedEnergySlices.first?.startY, 0)
        expectEqual(mismatchedEnergySlices.last?.endY, 2400)

        var noisyEnergies = [Double](repeating: 0.5, count: 2400)
        noisyEnergies[795] = .nan
        noisyEnergies[800] = .infinity
        let nanEnergySlices = LongImagePagePlanner.planPages(
            imageWidth: 600,
            imageHeight: 2400,
            rowEnergies: noisyEnergies,
            aspect: .threeByFour,
            searchWindowFraction: -.infinity,
            minimumSliceHeightFraction: .nan
        )
        expectEqual(nanEnergySlices.first?.startY, 0)
        expectEqual(nanEnergySlices.last?.endY, 2400)

        let shortBuf = [UInt8](repeating: 255, count: 16)
        shortBuf.withUnsafeBufferPointer { buf in
            expectEqual(LongImagePagePlanner.computeRowEnergyProfile(pixels: buf, width: 8, height: 4, bytesPerRow: 16), [])
            expectEqual(LongImagePagePlanner.computeRowEnergyProfile(pixels: buf, width: 4, height: 4, bytesPerRow: 0), [])
            expectEqual(LongImagePagePlanner.computeRowEnergyProfile(pixels: buf, width: 4, height: 4, bytesPerRow: -16), [])
            expectEqual(LongImagePagePlanner.computeRowEnergyProfile(pixels: buf, width: 4, height: 4, bytesPerRow: 16), [])
        }

        let ultraTallSlices = LongImagePagePlanner.planPages(
            imageWidth: 100,
            imageHeight: 25_000,
            rowEnergies: [Double](repeating: 0.3, count: 25_000),
            aspect: .nineBySixteen
        )
        expectTrue(ultraTallSlices.count > 100)
        expectEqual(ultraTallSlices.first?.startY, 0)
        expectEqual(ultraTallSlices.last?.endY, 25_000)
        for idx in 1..<ultraTallSlices.count {
            expectTrue(ultraTallSlices[idx - 1].height > 0)
            expectEqual(ultraTallSlices[idx].startY, ultraTallSlices[idx - 1].endY)
        }

        // 3. PersistentSettings / QuickAction: lossy array decode, unknown backdrop/chrome fallback, non-finite safety
        let validQuickID = UUID().uuidString
        let invalidActionID = UUID().uuidString
        let invalidPosID = UUID().uuidString
        let lossySettingsJSON = Data("""
        {
          "schemaVersion": 1,
          "isMonitoringPaused": true,
          "quickActions": [
            {"id":"\(validQuickID)","action":"sendToPreferredAgent","source":"image","position":2,"hotKey":{"keyCode":0,"modifierFlags":0}},
            {"id":"\(invalidActionID)","action":"unknownFutureAction","source":"all","position":1,"hotKey":{"keyCode":0,"modifierFlags":0}},
            {"id":"\(invalidPosID)","action":"paste","source":"all","position":9,"hotKey":{"keyCode":0,"modifierFlags":0}},
            "corrupt-item"
          ],
          "customAgentDescriptors": [
            {"id":"valid-agent","displayName":"Valid Agent","macosBundleIdentifiers":[],"macosAppNames":[],"windowsExecutableHints":[],"cliCommandNames":["valid"],"capabilities":4,"pathReferenceStyle":"atPrefix","isBuiltIn":false,"isEnabled":true},
            {"id":"missing-name"},
            123
          ],
          "agentEndpoints": [
            {"id":"ep-valid","name":"Local","baseURL":"http://127.0.0.1:11434/v1","modelIdentifier":"qwen2.5","protocolKind":"openAICompatible"},
            {"id":"ep-corrupt","name":42},
            false
          ],
          "screenshotStyle": {
            "backdropPreset": "unknownFutureBackdrop",
            "windowChrome": "unknownFutureChrome"
          }
        }
        """.utf8)
        let decodedLossy = try JSONDecoder().decode(PersistentSettings.self, from: lossySettingsJSON).domainSettings
        expectTrue(decodedLossy.isMonitoringPaused)
        expectEqual(decodedLossy.quickActions.count, 1)
        expectEqual(decodedLossy.quickActions.first?.id.uuidString, validQuickID)
        expectEqual(decodedLossy.quickActions.first?.action, .sendToPreferredAgent)
        expectEqual(decodedLossy.customAgentDescriptors.map(\.id), ["valid-agent"])
        expectEqual(decodedLossy.agentEndpoints.map(\.id), ["ep-valid"])
        expectEqual(decodedLossy.screenshotStyle.backdropPreset, .none)
        expectEqual(decodedLossy.screenshotStyle.windowChrome, .none)

        let nonFiniteStyle = ScreenshotStyle(
            cornerRadius: .nan,
            shadowBlur: .infinity,
            contentPadding: -.infinity,
            strokeWidthNormalized: .nan,
            textFontNormalized: .infinity,
            mosaicBlockSize: .nan,
            rectangleCornerRadius: .infinity,
            highlighterOpacity: .nan
        )
        expectEqual(nonFiniteStyle.cornerRadius, 0)
        expectEqual(nonFiniteStyle.shadowBlur, 18)
        expectEqual(nonFiniteStyle.contentPadding, 24)
        expectEqual(nonFiniteStyle.strokeWidthNormalized, ScreenshotStyle.defaultStrokeWidthNormalized)
        expectEqual(nonFiniteStyle.textFontNormalized, ScreenshotStyle.defaultTextFontNormalized)
        expectEqual(nonFiniteStyle.mosaicBlockSize, ScreenshotStyle.defaultMosaicBlockSize)
        expectEqual(nonFiniteStyle.rectangleCornerRadius, 0)
        expectEqual(nonFiniteStyle.highlighterOpacity, ScreenshotStyle.defaultHighlighterOpacity)

        // 4. ModelEndpointPolicy: Anthropic deriveModelsURL, scalar error fallback, empty userinfo, loopback host checks
        expectEqual(
            ModelEndpointPolicy.deriveModelsURL(from: "https://api.anthropic.com/v1", protocolKind: .anthropicMessages)?.absoluteString,
            "https://api.anthropic.com/v1/models"
        )
        expectEqual(
            ModelEndpointPolicy.deriveModelsURL(from: "https://api.anthropic.com/v1/messages", protocolKind: .anthropicMessages)?.absoluteString,
            "https://api.anthropic.com/v1/models"
        )
        expectEqual(
            ModelEndpointPolicy.extractErrorMessage(from: Data(#"{"error":"rate_limit","message":"Too many requests"}"#.utf8)),
            "Too many requests"
        )
        expectEqual(
            ModelEndpointPolicy.extractErrorMessage(from: Data(#"{"error":{"message":400},"detail":"Bad input"}"#.utf8)),
            "Bad input"
        )
        switch ModelEndpointPolicy.normalizeEndpoint("https://@api.openai.com/v1") {
        case .failure(.embeddedCredentials):
            break
        default:
            expectTrue(false, "Expected empty-userinfo URL to fail with embeddedCredentials")
        }
        expectTrue(ModelEndpointPolicy.isLoopbackHost("localhost"))
        expectTrue(ModelEndpointPolicy.isLoopbackHost("127.0.0.1"))
        expectTrue(ModelEndpointPolicy.isLoopbackHost("::1"))
        expectTrue(ModelEndpointPolicy.isLoopbackHost("[::1]"))
        expectFalse(ModelEndpointPolicy.isLoopbackHost("127.0.0.2"))
        expectFalse(ModelEndpointPolicy.isLoopbackHost("api.openai.com"))

        // 6. Headless adapter ID parity check
        let headlessIDs = Set(
            AgentRegistry.builtInDescriptors
                .filter { $0.capabilities.contains(.supportsHeadlessExecution) }
                .map(\.id)
        )
        for expectedID in ["claude-code-cli", "codex-cli", "antigravity-cli", "gemini-cli", "opencode-cli", "qwen-cli", "kimi-cli"] {
            expectTrue(headlessIDs.contains(expectedID), "Expected built-in headless descriptor '\(expectedID)'")
        }
    }

    private static func localAgentProtocolAndParsers() {
        // 1. Provider ID encoding & parsing
        let cliID = LocalAgentProviderID.cliID(for: "claude-code-cli")
        expectEqual(cliID, "cli:claude-code-cli")
        expectEqual(LocalAgentProviderID.parseCLIID(from: cliID), "claude-code-cli")
        expectTrue(LocalAgentProviderID.isCLI(cliID))
        expectNil(LocalAgentProviderID.parseCLIID(from: "endpoint-openai-1"))
        expectNil(LocalAgentProviderID.parseCLIID(from: "cli:   "))

        // 2. Claude stream-json parsing
        let claudeAssistant = #"{"type":"assistant","message":{"content":[{"type":"text","text":"hello"}]}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(claudeAssistant, format: .claudeStreamJSON),
            [.textSnapshot("hello")]
        )
        let claudeResult = #"{"type":"result","is_error":false,"result":"final answer"}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(claudeResult, format: .claudeStreamJSON),
            [.finalText("final answer"), .completed]
        )
        let claudeErr = #"{"type":"result","is_error":true,"result":"rate limited"}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(claudeErr, format: .claudeStreamJSON),
            [.error("rate limited"), .completed]
        )

        // 3. Codex JSONL parsing
        let codexMsg = #"{"type":"item.completed","item":{"type":"agent_message","text":"codex reply"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(codexMsg, format: .codexJSONL),
            [.finalText("codex reply")]
        )
        expectEqual(
            LocalAgentStreamParser.parseLine(#"{"type":"turn.completed","usage":{}}"#, format: .codexJSONL),
            [.completed]
        )
        expectEqual(
            LocalAgentStreamParser.parseLine(#"{"type":"item.started","item":{"type":"command_execution","command":"ls"}}"#, format: .codexJSONL),
            [.status("running_tool")]
        )
        let codexReason = #"{"type":"item.completed","item":{"type":"reasoning","text":"thinking"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(codexReason, format: .codexJSONL),
            [.status("thinking")]
        )

        // 4. Antigravity stream-json parsing (live `event` schema + fallback)
        let agyNativeDelta = #"{"event":"step_update","step_update":{"step_type":"agent_response","state":"ACTIVE","text_delta":"OK"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(agyNativeDelta, format: .agyStreamJSON),
            [.textDelta("OK")]
        )
        let agyNativeResult = #"{"event":"result","result":{"status":"SUCCESS","response":"OK\n"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(agyNativeResult, format: .agyStreamJSON),
            [.finalText("OK"), .completed]
        )
        let agyNativeError = #"{"event":"result","result":{"status":"ERROR","error":"quota exceeded"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(agyNativeError, format: .agyStreamJSON),
            [.error("quota exceeded"), .completed]
        )

        // 4c. CLI model / effort preferences: sanitizing, defaults, upsert, legacy settings decode
        expectEqual(LocalAgentCLIPreference.sanitizedModel(" sonnet "), "sonnet")
        expectEqual(LocalAgentCLIPreference.sanitizedModel("dipath/gpt-6.2-sol"), "dipath/gpt-6.2-sol")
        expectEqual(LocalAgentCLIPreference.sanitizedModel("--dangerously-skip-permissions"), "")
        expectEqual(LocalAgentCLIPreference.sanitizedModel("opus; rm -rf"), "")
        expectEqual(LocalAgentCLIPreference.normalizedEffort("HIGH"), "high")
        expectEqual(LocalAgentCLIPreference.normalizedEffort("ultra-mega"), "")
        let defaultPref = LocalAgentCLIPreference.preference(for: "codex-cli", in: [])
        expectEqual(defaultPref.model, "")
        expectEqual(defaultPref.effort, "low")
        let upserted = LocalAgentCLIPreference.upserting(
            LocalAgentCLIPreference(agentID: "claude-code-cli", model: "haiku", effort: "medium"),
            into: [LocalAgentCLIPreference(agentID: "claude-code-cli", model: "opus", effort: "max")]
        )
        expectEqual(upserted, [LocalAgentCLIPreference(agentID: "claude-code-cli", model: "haiku", effort: "medium")])
        let legacySettings = try! JSONDecoder().decode(PersistentSettings.self, from: Data("{}".utf8)).domainSettings
        expectEqual(legacySettings.localAgentCLIPreferences, [])
        var roundTripSettings = AppSettings()
        roundTripSettings.localAgentCLIPreferences = upserted
        let roundTripped = try! JSONDecoder().decode(
            PersistentSettings.self,
            from: try! JSONEncoder().encode(PersistentSettings(settings: roundTripSettings))
        ).domainSettings
        expectEqual(roundTripped.localAgentCLIPreferences, upserted)

        // 4d. Model catalog parsers
        let codexCatalog = #"{"models":[{"slug":"gpt-a","display_name":"GPT A","visibility":"list"},{"slug":"hidden","visibility":"hide"},{"slug":"gpt-a"}]}"#
        expectEqual(
            LocalAgentModelCatalogParser.parseCodexModels(codexCatalog),
            [LocalAgentModelOption(id: "gpt-a", displayName: "GPT A")]
        )
        let agyCatalog = "Fetching available models...\ngemini-4-neon-low\tGemini Neon (Low)\nclaude-sonnet-5-5-low\tClaude Sonnet 5.5 (Low)\n"
        expectEqual(
            LocalAgentModelCatalogParser.parseAgyModels(agyCatalog),
            [
                LocalAgentModelOption(id: "gemini-4-neon-low", displayName: "Gemini Neon (Low)"),
                LocalAgentModelOption(id: "claude-sonnet-5-5-low", displayName: "Claude Sonnet 5.5 (Low)")
            ]
        )

        let agyOptions = LocalAgentModelCatalogParser.parseAgyModels(
            "gemini-4-neon-high\tNeon (High)\ngemini-4-neon-low\tNeon (Low)\nclaude-sonnet-5-5-low\tSonnet (Low)\n"
        )
        expectEqual(LocalAgentCLIPreference.suggestedDefaultModel(agentID: "antigravity-cli", options: agyOptions), "gemini-4-neon-low")
        expectNil(LocalAgentCLIPreference.suggestedDefaultModel(agentID: "codex-cli", options: agyOptions))

        // 4e. ⌘K dock placement: stays on screen and grows away from the selection
        let smallSelection = ScreenshotRect(x: 400, y: 200, width: 300, height: 200)
        let belowDock = ScreenshotAgentDockPlacement.resolve(
            selection: smallSelection,
            obstacles: [ScreenshotRect(x: 350, y: 410, width: 400, height: 44)],
            dockWidth: 560, dockHeight: 120, expandedHeight: 380,
            canvasWidth: 1440, canvasHeight: 900
        )
        expectEqual(belowDock.frame.y, 464, "dock should sit under the toolbar")
        expectEqual(belowDock.frame.midX, smallSelection.midX)
        let bottomSelection = ScreenshotRect(x: 100, y: 600, width: 300, height: 250)
        let aboveShort = ScreenshotAgentDockPlacement.resolve(
            selection: bottomSelection, dockWidth: 560, dockHeight: 120, expandedHeight: 380,
            canvasWidth: 1440, canvasHeight: 900
        )
        let aboveTall = ScreenshotAgentDockPlacement.resolve(
            selection: bottomSelection, dockWidth: 560, dockHeight: 360, expandedHeight: 380,
            canvasWidth: 1440, canvasHeight: 900
        )
        expectEqual(aboveShort.frame.maxY, 590, "dock above selection keeps its bottom edge anchored")
        expectEqual(aboveTall.frame.maxY, 590, "growing conversation extends upward, not off screen")
        expectEqual(aboveShort.frame.x, 12, "dock is clamped inside the left screen margin")
        let fullScreen = ScreenshotAgentDockPlacement.resolve(
            selection: ScreenshotRect(x: 0, y: 0, width: 1440, height: 900),
            dockWidth: 560, dockHeight: 2000, expandedHeight: 380,
            canvasWidth: 1440, canvasHeight: 900
        )
        expectTrue(fullScreen.frame.minY >= 12 && fullScreen.frame.maxY <= 888, "dock never overflows the screen")
        let dragged = ScreenshotAgentDockPlacement.resolve(
            selection: smallSelection, dockWidth: 560, dockHeight: 300, expandedHeight: 380,
            canvasWidth: 1440, canvasHeight: 900, manualOrigin: (x: 1300, y: 850)
        )
        expectEqual(dragged.frame.x, 1440 - 12 - 560)
        expectEqual(dragged.frame.maxY, 888)

        // 4a. Hover quick-action bubble placement: prefers below toolbar, flips above to avoid selection
        let normalSel = ScreenshotRect(x: 300, y: 120, width: 600, height: 320)
        let toolbarBelow = ScreenshotRect(x: 320, y: 452, width: 560, height: 76)
        let aiButtonBelow = ScreenshotRect(x: 720, y: 456, width: 32, height: 32)
        let bubbleBelow = ScreenshotAgentQuickBubblePlacement.resolve(
            buttonFrame: aiButtonBelow,
            toolbarFrame: toolbarBelow,
            selection: normalSel,
            bubbleWidth: 460,
            bubbleHeight: 38,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(bubbleBelow.edge, .below, "bubble appears below toolbar when room is clear of selection")
        expectTrue(bubbleBelow.frame.minY > toolbarBelow.maxY)
        expectNil(bubbleBelow.frame.intersection(with: normalSel))

        let bottomSel = ScreenshotRect(x: 300, y: 520, width: 600, height: 340)
        let toolbarAbove = ScreenshotRect(x: 320, y: 430, width: 560, height: 76)
        let aiButtonAbove = ScreenshotRect(x: 720, y: 434, width: 32, height: 32)
        let bubbleAbove = ScreenshotAgentQuickBubblePlacement.resolve(
            buttonFrame: aiButtonAbove,
            toolbarFrame: toolbarAbove,
            selection: bottomSel,
            bubbleWidth: 460,
            bubbleHeight: 38,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(bubbleAbove.edge, .above, "bubble flips above toolbar so it never covers the selection below")
        expectTrue(bubbleAbove.frame.maxY < toolbarAbove.minY)
        expectNil(bubbleAbove.frame.intersection(with: bottomSel))

        // 4a-2. Top-left AI working badge placement: prefers outside top-left, tucks inside when near top edge
        let badgeOuter = ScreenshotAgentWorkingBadgePlacement.resolve(
            selection: normalSel,
            previewPadding: 0,
            badgeWidth: 160,
            badgeHeight: 24,
            obstacles: [toolbarBelow],
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(badgeOuter.minX, normalSel.minX)
        expectTrue(badgeOuter.maxY < normalSel.minY)

        let topEdgeSel = ScreenshotRect(x: 100, y: 8, width: 500, height: 300)
        let badgeInner = ScreenshotAgentWorkingBadgePlacement.resolve(
            selection: topEdgeSel,
            previewPadding: 0,
            badgeWidth: 160,
            badgeHeight: 24,
            obstacles: [],
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectTrue(badgeInner.minY >= topEdgeSel.minY, "tucks inside top-left when selection touches screen top")
        expectTrue(badgeInner.minX >= topEdgeSel.minX)

        // 4b. OpenCode `run --format json` parsing (text parts + error events that exit 0)
        let ocText = #"{"type":"text","sessionID":"s","part":{"type":"text","text":"OK"}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(ocText, format: .opencodeJSON),
            [.textDelta("OK")]
        )
        let ocError = #"{"type":"error","error":{"name":"APIError","data":{"message":"Update OpenCode","statusCode":426}}}"#
        expectEqual(
            LocalAgentStreamParser.parseLine(ocError, format: .opencodeJSON),
            [.error("Update OpenCode")]
        )

        // 5. Action plan parser: strict JSON, fenced JSON with inline args, and plain-text Q&A fallback
        let strictPlan = LocalAgentActionPlanParser.parse(
            #"{"message":"已打码","actions":[{"tool":"add_mosaic","arguments":{"targets":["alice@example.com"]}}]}"#
        )
        expectTrue(strictPlan.usedStructuredJSON)
        expectEqual(strictPlan.message, "已打码")
        expectEqual(strictPlan.actions.count, 1)
        expectEqual(strictPlan.actions.first?.tool, "add_mosaic")

        let fencedPlan = LocalAgentActionPlanParser.parse("""
        好的，已为您规划标注：
        ```json
        {"message": "标出报错位置", "actions": [{"tool": "add_highlight_box", "targetText": "NullPointerException", "color": "red"}]}
        ```
        """)
        expectTrue(fencedPlan.usedStructuredJSON)
        expectEqual(fencedPlan.message, "标出报错位置")
        expectEqual(fencedPlan.actions.count, 1)
        expectEqual(fencedPlan.actions.first?.tool, "add_highlight_box")
        expectTrue(fencedPlan.actions.first?.argumentsJSON.contains("NullPointerException") == true)

        let plainQA = LocalAgentActionPlanParser.parse("这个报错是因为端口号 8080 已被占用。")
        expectFalse(plainQA.usedStructuredJSON)
        expectEqual(plainQA.message, "这个报错是因为端口号 8080 已被占用。")
        expectEqual(plainQA.actions.count, 0)

        // 6. Translation parser
        expectEqual(
            LocalAgentTranslationParser.parse(#"{"translations":["你好","世界"]}"#, expectedCount: 2),
            ["你好", "世界"]
        )
        expectEqual(
            LocalAgentTranslationParser.parse("```json\n[\"保存\",\"取消\"]\n```", expectedCount: 2),
            nil
        )
        expectEqual(
            LocalAgentTranslationParser.parse(#"["保存","取消"]"#, expectedCount: 2),
            ["保存", "取消"]
        )
        expectEqual(
            LocalAgentTranslationParser.parse("这是一段单行翻译", expectedCount: 1),
            ["这是一段单行翻译"]
        )
    }

    private static func screenshotFramingModelsLayoutAndPlacement() throws {
        // 1. Legacy decode defaults new framing fields safely & round-trips new presets/fields
        let legacyJSON = #"{"cornerRadius":8,"contentPadding":20,"backdropPreset":"arcticAurora","windowChrome":"macosDark"}"#
        let decodedLegacy = try JSONDecoder().decode(ScreenshotStyle.self, from: Data(legacyJSON.utf8))
        expectEqual(decodedLegacy.cardBorderEnabled, false)
        expectEqual(decodedLegacy.backdropAspectRatio, .adaptive)

        var styled = ScreenshotStyle(
            cornerRadius: 14,
            shadowEnabled: true,
            contentPadding: 32,
            backdropPreset: .pureWhite,
            windowChrome: .macosLight,
            cardBorderEnabled: true,
            backdropAspectRatio: .sixteenByNine
        )
        let encoded = try JSONEncoder().encode(styled)
        let roundTripped = try JSONDecoder().decode(ScreenshotStyle.self, from: encoded)
        expectEqual(roundTripped.backdropPreset, .pureWhite)
        expectEqual(roundTripped.windowChrome, .macosLight)
        expectEqual(roundTripped.cardBorderEnabled, true)
        expectEqual(roundTripped.backdropAspectRatio, .sixteenByNine)
        expectTrue(roundTripped.backdropPreset.isLightSurface)
        expectFalse(ScreenshotBackdropPreset.obsidianBlack.isLightSurface)
        expectTrue(roundTripped.matchesAppearance(of: styled))

        // Appearance matching ignores annotation-tool changes so "Session vs Default" stays exact.
        styled.lastAnnotationTool = .arrow
        styled.arrowCurved = true
        expectTrue(roundTripped.matchesAppearance(of: styled))
        styled.cardBorderEnabled = false
        expectFalse(roundTripped.matchesAppearance(of: styled))

        // 2. Unified framed layout honors exact slider values (never silently overrides 0 padding/corner)
        let zeroPadStyle = ScreenshotStyle(
            cornerRadius: 0,
            shadowEnabled: false,
            contentPadding: 0,
            backdropPreset: .arcticAurora,
            windowChrome: .macosDark
        )
        let zeroPadLayout = ScreenshotExportLayout.framedLayout(
            contentWidth: 400,
            contentHeight: 300,
            style: zeroPadStyle,
            scale: 1.0
        )
        expectEqual(zeroPadLayout.chromeHeight, 28)
        expectEqual(zeroPadLayout.paddingX, 0)
        expectEqual(zeroPadLayout.paddingY, 0)
        expectEqual(zeroPadLayout.cornerRadius, 0)
        expectEqual(zeroPadLayout.shadowBlur, 0)
        expectEqual(zeroPadLayout.canvasWidth, 400)
        expectEqual(zeroPadLayout.canvasHeight, 328)
        expectEqual(zeroPadLayout.topExtensionFromContent, 28)

        // 3. Fixed outer aspect ratio expands backdrop padding without shrinking content
        let ratioStyle = ScreenshotStyle(
            cornerRadius: 12,
            shadowEnabled: true,
            contentPadding: 20,
            backdropPreset: .midnightSlate,
            windowChrome: .macosDark,
            cardBorderEnabled: true,
            backdropAspectRatio: .sixteenByNine
        )
        let ratioLayout = ScreenshotExportLayout.framedLayout(
            contentWidth: 400,
            contentHeight: 300,
            style: ratioStyle,
            scale: 1.0
        )
        expectEqual(ratioLayout.cardWidth, 400)
        expectEqual(ratioLayout.cardHeight, 328)
        expectTrue(abs((ratioLayout.canvasWidth / ratioLayout.canvasHeight) - (16.0 / 9.0)) < 0.001)
        expectTrue(ratioLayout.paddingX >= 20 && ratioLayout.paddingY >= 20)
        expectTrue(ratioLayout.shadowBlur > 0)

        // Pixel-aligned retina export matches 2x framed layout cleanly
        let retina = ScreenshotExportLayout.pixelAlignedFramedLayout(
            imageWidth: 800,
            imageHeight: 600,
            style: ratioStyle,
            selectionWidthPoints: 400
        )
        expectEqual(retina.scale, 2.0)
        expectEqual(retina.chromeHeight, 56)
        expectEqual(retina.cardWidth, 800)
        expectEqual(retina.cardHeight, 656)
        expectEqual(retina.canvasWidth, retina.cardWidth + retina.paddingX * 2)
        expectEqual(retina.canvasHeight, retina.cardHeight + retina.paddingY * 2)

        // 4. Toolbar & size badge respect asymmetric topInset (windowChrome + backdrop padding)
        let sel = ScreenshotRect(x: 200, y: 200, width: 400, height: 240)
        let badgeWithoutChrome = ScreenshotToolbarPlacement.sizeBadgeCenter(
            selection: sel,
            previewPadding: 20,
            topInset: 20,
            badgeWidth: 100,
            badgeHeight: 22,
            toolbarFrame: nil,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        let badgeWithChrome = ScreenshotToolbarPlacement.sizeBadgeCenter(
            selection: sel,
            previewPadding: 20,
            topInset: 48,
            badgeWidth: 100,
            badgeHeight: 22,
            toolbarFrame: nil,
            canvasWidth: 1440,
            canvasHeight: 900
        )
        expectEqual(badgeWithoutChrome.y - badgeWithChrome.y, 28)
    }

    private static func clipboardImageFilePolicyAndSqliteImageFilter() throws {
        // 1. Extension classifier rejects false positives (.png.zip, folder.png/file.txt)
        expectTrue(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/Desktop/photo.PNG"))
        expectTrue(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/Desktop/shot.webp"))
        expectTrue(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/Desktop/pic.heic"))
        expectFalse(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/Desktop/photo.png.zip"))
        expectFalse(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/my.png/report.pdf"))
        expectFalse(ClipboardImageFileClassifier.isImageFilePath("/Users/demo/Desktop/notes.pdf"))

        // 2. Capture policy (Option A):
        // Finder image copies ALWAYS stay `.files` (even if Finder adds icon TIFF bitmap)
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/Desktop/a.png"],
                hasImageBitmap: true,
                sourceBundleIdentifier: "com.apple.finder"
            ),
            .files
        )
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/Desktop/a.png", "/Users/demo/Desktop/b.jpg"],
                hasImageBitmap: false,
                sourceBundleIdentifier: "com.apple.finder"
            ),
            .files
        )
        // WeChat single image file -> ingest as `.image` with bitmap fallback
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/chat.jpg"],
                hasImageBitmap: true,
                sourceBundleIdentifier: "com.tencent.xinWeChat"
            ),
            .imageFile(
                path: "/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/chat.jpg",
                fallbackToPasteboardBitmap: true
            )
        )
        // WeChat extensionless cache file inside Containers with bitmap -> `.imageFile`
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/tmp/img_cache_01"],
                hasImageBitmap: true,
                sourceBundleIdentifier: "com.tencent.xinWeChat",
                homeDirectory: "/Users/demo",
                temporaryDirectory: "/var/folders/xx/T/"
            ),
            .imageFile(
                path: "/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/tmp/img_cache_01",
                fallbackToPasteboardBitmap: true
            )
        )
        // WeChat non-image document -> `.files`
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/Library/Containers/com.tencent.xinWeChat/Data/Documents/spec.pdf"],
                hasImageBitmap: false,
                sourceBundleIdentifier: "com.tencent.xinWeChat"
            ),
            .files
        )
        // Non-Finder multiple image files -> `.files`
        expectEqual(
            ClipboardContentPolicy.decideForFileURLs(
                ["/Users/demo/1.png", "/Users/demo/2.png"],
                hasImageBitmap: false,
                sourceBundleIdentifier: "com.tencent.xinWeChat"
            ),
            .files
        )

        // 3. SQLite `HistoryQuery.Kind.image` includes `.image` AND image `.file` records (single & multi-select)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteplus-image-filter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SQLiteDatabaseStore(
            databaseURL: dir.appendingPathComponent("pasteplus.sqlite")
        )
        try store.open()
        defer { store.close() }

        let base = Date().addingTimeInterval(-120)
        let realImage = ClipboardRecord.fixture(
            kind: .image,
            preview: "图片 10 KB",
            imagePath: "real.png",
            contentHash: "hash-real-image",
            createdAt: base.addingTimeInterval(10)
        )
        let finderSingleImage = try ClipboardRecordFactory.record(
            from: .files(["/Users/demo/Desktop/photo.PNG"]),
            now: base.addingTimeInterval(20)
        )
        let finderMultiImage = try ClipboardRecordFactory.record(
            from: .files(["/Users/demo/Desktop/1.jpg", "/Users/demo/Desktop/2.webp"]),
            now: base.addingTimeInterval(30)
        )
        let finderPDF = try ClipboardRecordFactory.record(
            from: .files(["/Users/demo/Desktop/report.pdf"]),
            now: base.addingTimeInterval(40)
        )
        let fakePngArchive = try ClipboardRecordFactory.record(
            from: .files(["/Users/demo/Desktop/photo.png.zip"]),
            now: base.addingTimeInterval(50)
        )
        let plainText = try ClipboardRecordFactory.record(
            from: .text("hello.png"),
            now: base.addingTimeInterval(60)
        )

        for record in [realImage, finderSingleImage, finderMultiImage, finderPDF, fakePngArchive, plainText] {
            _ = try store.upsertRecord(record, limits: .default)
        }

        let imagePage = try store.fetchHistoryPage(HistoryQuery(kind: .image, limit: 50))
        let imageIDs = Set(imagePage.records.map(\.id))
        expectEqual(imagePage.records.count, 3)
        expectTrue(imageIDs.contains(realImage.id))
        expectTrue(imageIDs.contains(finderSingleImage.id))
        expectTrue(imageIDs.contains(finderMultiImage.id))
        expectFalse(imageIDs.contains(finderPDF.id))
        expectFalse(imageIDs.contains(fakePngArchive.id))
        expectFalse(imageIDs.contains(plainText.id))

        // HistoryDeletion count & predicate match SQLite 1:1
        let imageDeletion = HistoryDeletion(kind: .image, includingFavorites: true)
        expectEqual(try store.deletionCount(imageDeletion), 3)
        expectTrue(imageDeletion.matches(realImage))
        expectTrue(imageDeletion.matches(finderSingleImage))
        expectTrue(imageDeletion.matches(finderMultiImage))
        expectFalse(imageDeletion.matches(finderPDF))
        expectFalse(imageDeletion.matches(fakePngArchive))
        expectFalse(imageDeletion.matches(plainText))
    }

    private static func modelEndpointPresetsAndParameterCompatibility() {
        let presetsByID = Dictionary(
            uniqueKeysWithValues: ModelEndpointPreset.builtInPresets.map { ($0.id, $0) }
        )
        expectEqual(presetsByID["anthropic"]?.defaultModel, "claude-sonnet-5-5")
        expectEqual(presetsByID["openai"]?.defaultModel, "gpt-6-luna")
        expectEqual(presetsByID["openrouter"]?.defaultModel, "openai/gpt-6-luna")
        expectEqual(presetsByID["aimlapi"]?.name, "AI/ML API")
        expectEqual(presetsByID["aimlapi"]?.baseURL, "https://api.aimlapi.com/v1")
        expectEqual(presetsByID["aimlapi"]?.protocolKind, .openAICompatible)
        expectEqual(presetsByID["aimlapi"]?.defaultModel, "openai/gpt-6-luna")
        expectEqual(presetsByID["aimlapi"]?.isLocalLoopback, false)

        // Next-gen OpenAI / reasoning models reject custom temperature & require max_completion_tokens
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "gpt-6-luna"))
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "openai/gpt-6-luna"))
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "gpt-5"))
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "gpt-5.2"))
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "o3-mini"))
        expectFalse(ModelEndpointPolicy.supportsCustomTemperature(forModel: "o4-mini"))
        expectTrue(ModelEndpointPolicy.usesMaxCompletionTokens(forModel: "gpt-6-luna"))
        expectTrue(ModelEndpointPolicy.usesMaxCompletionTokens(forModel: "openai/gpt-6-luna"))

        // Classic / third-party OpenAI-compatible models keep standard temperature & max_tokens
        expectTrue(ModelEndpointPolicy.supportsCustomTemperature(forModel: "deepseek-chat"))
        expectTrue(ModelEndpointPolicy.supportsCustomTemperature(forModel: "Qwen/Qwen2.5-VL-72B-Instruct"))
        expectTrue(ModelEndpointPolicy.supportsCustomTemperature(forModel: "glm-4v-flash"))
        expectTrue(ModelEndpointPolicy.supportsCustomTemperature(forModel: "claude-sonnet-5-5"))
        expectFalse(ModelEndpointPolicy.usesMaxCompletionTokens(forModel: "deepseek-chat"))
        expectFalse(ModelEndpointPolicy.usesMaxCompletionTokens(forModel: "gpt-4o-mini"))
    }

    private static func localAgentTimingFormattingAndStreamPhase() {
        // Stream event phase classification
        expectTrue(LocalAgentStreamEvent.status("init").marksModelPhaseStart)
        expectTrue(LocalAgentStreamEvent.status("thinking").marksModelPhaseStart)
        expectTrue(LocalAgentStreamEvent.textDelta("hi").marksModelPhaseStart)
        expectTrue(LocalAgentStreamEvent.textSnapshot("hello").marksModelPhaseStart)
        expectFalse(LocalAgentStreamEvent.finalText("done").marksModelPhaseStart)
        expectFalse(LocalAgentStreamEvent.error("boom").marksModelPhaseStart)
        expectFalse(LocalAgentStreamEvent.completed.marksModelPhaseStart)

        // CLI timing with meaningful invocation vs thinking breakdown
        let cliTiming = LocalAgentTiming(totalSeconds: 5.4, invocationSeconds: 1.8, thinkingSeconds: 3.6)
        expectTrue(cliTiming.hasBreakdown)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(cliTiming.shortSummary, "用时 5.4s")
            expectEqual(cliTiming.detailedSummary, "用时 5.4s（调用 1.8s · 思考 3.6s）")
            expectEqual(cliTiming.compactSummary, "5.4s（调用 1.8s · 思考 3.6s）")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(cliTiming.shortSummary, "5.4s")
            expectEqual(cliTiming.detailedSummary, "5.4s (CLI 1.8s · Model 3.6s)")
            expectEqual(cliTiming.compactSummary, "5.4s (CLI 1.8s · Model 3.6s)")
        }

        // HTTP / System translation timing without CLI breakdown
        let httpTiming = LocalAgentTiming(totalSeconds: 1.24)
        expectFalse(httpTiming.hasBreakdown)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(httpTiming.detailedSummary, "用时 1.2s")
            expectEqual(httpTiming.compactSummary, "1.2s")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(httpTiming.detailedSummary, "1.2s")
        }

        // Sub-0.05s breakdown collapses cleanly without noisy 0.0s split
        let tinySplit = LocalAgentTiming(totalSeconds: 3.2, invocationSeconds: 3.19, thinkingSeconds: 0.01)
        expectFalse(tinySplit.hasBreakdown)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(tinySplit.detailedSummary, "用时 3.2s")
        }

        // Sub-0.05s total renders as <0.1s
        let instantTiming = LocalAgentTiming(totalSeconds: 0.02)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(instantTiming.shortSummary, "用时 <0.1s")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(instantTiming.shortSummary, "<0.1s")
        }

        // Live ticking summary for CLI vs non-CLI
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 2.3, invocationSeconds: nil, isCLI: true),
                "调用 2s"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 5.7, invocationSeconds: 1.8, isCLI: true),
                "5s（调用 1.8s · 思考 3s）"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 3.4, invocationSeconds: nil, isCLI: false),
                "3s"
            )
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 2.3, invocationSeconds: nil, isCLI: true),
                "CLI 2s"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 5.7, invocationSeconds: 1.8, isCLI: true),
                "5s (CLI 1.8s · Model 3s)"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 3.4, invocationSeconds: nil, isCLI: false),
                "3s"
            )
        }
    }

    private static func ocrTextBoxHelperWireAndDispatch() {
        // The app parses the helper's stdout with the same codec the helper writes it with.
        let boxes = [
            OCRTextBox(text: "添加文件", x: 0.2, y: 0.25, width: 0.3, height: 0.04),
            OCRTextBox(text: "Hello \"world\"\n", x: 0, y: 0.9, width: 1, height: 0.1)
        ]
        expectEqual(OCRTextBoxRecognizer.decode(OCRTextBoxRecognizer.encode(boxes)), boxes)
        expectEqual(OCRTextBoxRecognizer.decode(OCRTextBoxRecognizer.encode([])), [])
        // Garbage or truncated helper output must fall back to in-process OCR, never yield partial results.
        expectEqual(OCRTextBoxRecognizer.decode(Data("not json".utf8)), nil)
        expectEqual(OCRTextBoxRecognizer.decode(Data(#"[{"text":"a","x":0"#.utf8)), nil)

        // Hidden subcommand only intercepts its own invocation; normal CLI arguments pass through.
        expectEqual(OCRTextBoxRecognizer.runHelperCommandIfRequested(["pasteplus"]), nil)
        expectEqual(OCRTextBoxRecognizer.runHelperCommandIfRequested(["pasteplus", "status"]), nil)
        expectEqual(OCRTextBoxRecognizer.runHelperCommandIfRequested(["pasteplus", "search", "__ocr-boxes"]), nil)
        expectEqual(OCRTextBoxRecognizer.runHelperCommandIfRequested(["pasteplus", "__ocr-boxes"]), 2)
        expectEqual(
            OCRTextBoxRecognizer.runHelperCommandIfRequested(["pasteplus", "__ocr-boxes", "/nonexistent/image.png"]),
            1
        )
    }

    /// 模拟实时文本的一个文字块：`lines` 是画面上的各行，`frames` 是对应外框（左下角原点）。
    private static func liveTextElement(_ lines: [String], frames: [CGRect]) -> LiveTextElement {
        var ranges: [NSRange] = []
        var location = 0
        for line in lines {
            let length = (line as NSString).length
            ranges.append(NSRange(location: location, length: length))
            location += length + 1
        }
        return LiveTextElement(
            text: lines.joined(separator: "\n"),
            rangeOfLine: { $0 < ranges.count ? ranges[$0] : NSRange(location: NSNotFound, length: 0) },
            frameOfRange: { range in ranges.firstIndex(of: range).map { frames[$0] } ?? .zero }
        )
    }

    /// 复制为 TSV、AI 助手和翻译直接使用实时文本的结果：行、文字和坐标都要与画面一致。
    private static func liveTextLinesKeepVisualRowsAndPositions() {
        let canvas = CGSize(width: 1000, height: 1000)

        // A wrapped paragraph is one element but must come back as one block per visual line, top-left based.
        let paragraph = liveTextElement(
            ["截图后可以直接识别文字 🎉", "再一键贴到屏幕上"],
            frames: [CGRect(x: 100, y: 850, width: 400, height: 50), CGRect(x: 100, y: 780, width: 300, height: 50)]
        )
        let lines = LiveTextLineLayout.blocks(from: [paragraph], canvas: canvas) ?? []
        expectEqual(lines.map(\.text), ["截图后可以直接识别文字 🎉", "再一键贴到屏幕上"])
        expectTrue(abs(lines[0].x - 0.1) < 1e-9 && abs(lines[0].y - 0.1) < 1e-9)
        expectTrue(abs(lines[0].width - 0.4) < 1e-9 && abs(lines[0].height - 0.05) < 1e-9)
        expectTrue(abs(lines[1].y - 0.17) < 1e-9)

        // Table cells arrive as separate elements; their positions alone must rebuild the grid.
        let rows = [["姓名", "金额"], ["张三", "1,280.50"], ["Alice Wong", "960.00"]]
        let cells = rows.enumerated().flatMap { row, columns in
            columns.enumerated().map { column, text in
                liveTextElement([text], frames: [CGRect(x: 50 + column * 450, y: 900 - row * 80, width: 120, height: 40)])
            }
        }
        let table = LiveTextLineLayout.blocks(from: cells, canvas: canvas) ?? []
        expectTrue(StructuredOCRFormatter.looksLikeTable(table))
        expectEqual(
            StructuredOCRFormatter.formatTable(table, format: .tsv),
            "姓名\t金额\n张三\t1,280.50\nAlice Wong\t960.00"
        )
        expectEqual(LiveTextLineLayout.blocks(from: [], canvas: canvas), [])
    }

    /// 取不到完整的行或位置时必须整体放弃，不能悄悄丢字或给出错误坐标。
    private static func liveTextLinesRejectIncompleteLayout() {
        let canvas = CGSize(width: 1000, height: 1000)
        let frame = CGRect(x: 10, y: 10, width: 100, height: 20)
        func blocks(
            _ text: String,
            frame: CGRect = frame,
            rangeOfLine: @escaping (Int) -> NSRange
        ) -> [StructuredOCRBlock]? {
            LiveTextLineLayout.blocks(
                from: [LiveTextElement(text: text, rangeOfLine: rangeOfLine, frameOfRange: { _ in frame })],
                canvas: canvas
            )
        }
        let none = NSRange(location: NSNotFound, length: 0)
        let whole: (Int) -> NSRange = { $0 == 0 ? NSRange(location: 0, length: 5) : none }

        expectEqual(blocks("hello", rangeOfLine: whole)?.map(\.text), ["hello"])
        // Line API missing, or always answering an empty range (must also terminate).
        expectEqual(blocks("hello") { _ in none }, nil)
        expectEqual(blocks("hello") { _ in NSRange(location: 0, length: 0) }, nil)
        // Text after the last line, text skipped between lines, and out-of-bounds or repeated ranges.
        expectEqual(blocks("hello world", rangeOfLine: whole), nil)
        expectEqual(blocks("hello world") { $0 == 0 ? NSRange(location: 6, length: 5) : none }, nil)
        expectEqual(blocks("hello") { _ in NSRange(location: 0, length: 9) }, nil)
        expectEqual(blocks("hello\nworld") { _ in NSRange(location: 0, length: 5) }, nil)
        // No usable position: view not laid out, infinite, or outside the picture.
        expectEqual(blocks("hello", frame: .zero, rangeOfLine: whole), nil)
        expectEqual(blocks("hello", frame: CGRect(x: CGFloat.infinity, y: 0, width: 1, height: 1), rangeOfLine: whole), nil)
        expectEqual(blocks("hello", frame: CGRect(x: 5000, y: 10, width: 100, height: 20), rangeOfLine: whole), nil)
    }

    /// 段落折行、代码和列表换行都照系统给的全文还原；对不上时也不能丢字。
    private static func liveTextLinesFollowSystemTranscript() {
        let rows = ["截图后直接识别，", "不用等待。", "Copy the table", "as TSV.", "let a = 1"].map {
            StructuredOCRBlock(text: $0, x: 0, y: 0, width: 1, height: 0.1)
        }
        let transcript = "截图后直接识别，不用等待。\nCopy the table as TSV.\nlet a = 1"
        let lines = LiveTextLineLayout.lines(rows, in: transcript)
        expectEqual(lines.map(\.separator), ["\n", "", "\n", " ", "\n"])
        expectEqual(LiveTextLineLayout.transcript(of: lines), transcript)

        let mismatched = LiveTextLineLayout.lines(rows, in: "Something else")
        expectEqual(LiveTextLineLayout.transcript(of: mismatched), rows.map(\.text).joined(separator: "\n"))
    }

    /// 太高或太宽的图分块识别：每块都在系统上限内，拼回来的每一行不多不少、位置正确，段落也接得上。
    private static func liveTextTilesCoverOversizedImages() {
        typealias Row = (text: String, frame: CGRect, separator: String)
        // What each tile reports: whole rows a few pixels off, cut ones as noise.
        func seen(_ rows: [Row], in tiles: [CGRect]) -> [(frame: CGRect, lines: [LiveTextLine])] {
            tiles.enumerated().map { index, tile in
                (tile, rows.filter { $0.frame.intersects(tile) }.map { row in
                    let visible = row.frame.intersection(tile)
                    return LiveTextLine(
                        block: StructuredOCRBlock(
                            text: visible == row.frame ? row.text : "cut",
                            x: (visible.minX - tile.minX) / tile.width,
                            y: (visible.minY - tile.minY + (index.isMultiple(of: 2) ? 3 : -3)) / tile.height,
                            width: visible.width / tile.width,
                            height: visible.height / tile.height
                        ),
                        separator: row.separator
                    )
                })
            }
        }
        // A column of 30px rows; every fifth one starts a new paragraph, the others are wrapped.
        func column(_ name: String, x: Int, height: Int) -> [Row] {
            stride(from: 5, to: height - 30, by: 47).enumerated().map { index, y in
                ("\(name)\(index).", CGRect(x: x, y: y, width: 400, height: 30), index.isMultiple(of: 5) ? "\n" : "")
            }
        }

        // Full-screen captures up to a 4K display stay in one piece, unless the system sees no text in them.
        let screen = CGRect(x: 0, y: 0, width: 3456, height: 2234)
        expectEqual(LiveTextLineLayout.tiles(width: 3456, height: 2234), [screen])
        expectEqual(LiveTextLineLayout.halves(of: screen), [
            CGRect(x: 0, y: 0, width: 3456, height: 1217),
            CGRect(x: 0, y: 1017, width: 3456, height: 1217)
        ])
        expectEqual(LiveTextLineLayout.halves(of: CGRect(x: 0, y: 0, width: 1600, height: 1000)), nil)
        expectEqual(LiveTextLineLayout.halves(of: CGRect(x: 0, y: 0, width: 3456, height: 700)), nil)
        for (width, height) in [(1200, 2401), (2400, 16_384), (10_240, 2880), (16_383, 8192)] {
            let canvas = CGSize(width: width, height: height)
            let tiles = LiveTextLineLayout.tiles(width: width, height: height)
            expectTrue(tiles.count > 1 && tiles.allSatisfy { $0.width < 8192 && $0.height <= 1800 })

            let rows = Set(tiles.map(\.minX)).sorted().flatMap { column("\(Int($0))-", x: Int($0) + 40, height: height) }
            let merged = LiveTextLineLayout.merge(seen(rows, in: tiles), canvas: canvas)
            expectEqual(merged.map(\.block.text), rows.map(\.text))
            expectEqual(
                LiveTextLineLayout.transcript(of: merged),
                rows.map { $0.separator + $0.text }.joined().trimmingCharacters(in: .newlines)
            )
            expectTrue(zip(merged.map(\.block), rows.map(\.frame)).allSatisfy { block, frame in
                abs(block.x * canvas.width - frame.minX) < 0.01 && abs(block.y * canvas.height - frame.minY) < 3.01
                    && abs(block.width * canvas.width - 400) < 0.01 && abs(block.height * canvas.height - 30) < 0.01
            })
        }

        // Side-by-side columns are each read to the end, and so is an article next to a short sidebar.
        // A chat with bubbles on both sides keeps its order, also when a tile reports the last ones side by side.
        let canvas = CGSize(width: 1200, height: 5000)
        let tiles = LiveTextLineLayout.tiles(width: 1200, height: 5000)
        let columns = column("L", x: 60, height: 5000) + column("R", x: 640, height: 5000)
        let chat = column("M", x: 60, height: 5000).enumerated().map { index, row -> Row in
            (row.text, row.frame.offsetBy(dx: index % 7 < 3 ? 0 : 580, dy: 0), "\n")
        }
        let sideways = chat[..<34] + chat[35...36] + [chat[34]] + chat[37...]
        for rows in [columns, column("L", x: 60, height: 5000) + column("R", x: 640, height: 900), chat, Array(sideways)] {
            let merged = LiveTextLineLayout.merge(seen(rows, in: tiles), canvas: canvas)
            expectEqual(
                LiveTextLineLayout.transcript(of: merged),
                rows.map { $0.separator + $0.text }.joined().trimmingCharacters(in: .newlines)
            )
        }

        // A two-column paper is read page by page, although each tile reports its columns across the page break.
        let paper = columns.filter { Int($0.frame.minY) % 1500 < 1200 }
        let pages = Dictionary(grouping: paper) { Int($0.frame.minY) / 1500 }.sorted { $0.key < $1.key }.flatMap(\.value)
        expectEqual(
            LiveTextLineLayout.merge(seen(paper, in: tiles), canvas: canvas).map(\.block.text),
            pages.map(\.text)
        )

        // One column ends right at the cut: the wrapped text of the other one never runs into it.
        let ended = column("L", x: 60, height: 5000) + column("R", x: 640, height: 1700)
        let merged = LiveTextLineLayout.merge(seen(ended, in: tiles), canvas: canvas)
        expectEqual(merged.count, ended.count)
        expectTrue(LiveTextLineLayout.transcript(of: merged).split(separator: "\n").allSatisfy {
            !($0.contains("L") && $0.contains("R"))
        })
    }

    private static func localAgentTimingRecognitionPhase() {
        // CLI call + slow first-time text recognition: recognition is its own segment and counted in the total.
        let cliCall = LocalAgentTiming(totalSeconds: 7.0, invocationSeconds: 1.8, thinkingSeconds: 5.2)
        let withRecognition = cliCall.addingRecognition(45)
        expectEqual(withRecognition.totalSeconds, 52)
        expectEqual(withRecognition.recognitionSeconds, 45)
        expectEqual(withRecognition.invocationSeconds, 1.8)
        expectTrue(abs((withRecognition.thinkingSeconds ?? 0) - 5.2) < 0.0001)
        expectTrue(withRecognition.hasRecognitionDetail)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(withRecognition.detailedSummary, "用时 52.0s（识别 45.0s · 调用 1.8s · 思考 5.2s）")
            expectEqual(withRecognition.compactSummary, "52.0s（识别 45.0s · 调用 1.8s · 思考 5.2s）")
            expectEqual(withRecognition.shortSummary, "用时 52.0s")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(withRecognition.detailedSummary, "52.0s (OCR 45.0s · CLI 1.8s · Model 5.2s)")
        }

        // System translation / HTTP endpoint (no CLI split): recognition shown as "included".
        let system = LocalAgentTiming(totalSeconds: 1.2).addingRecognition(30)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(system.detailedSummary, "用时 31.2s（含识别 30.0s）")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(system.detailedSummary, "31.2s (incl. OCR 30.0s)")
        }

        // Fast / cached recognition stays out of the summary but still counts toward the total.
        let fast = cliCall.addingRecognition(0.3)
        expectFalse(fast.hasRecognitionDetail)
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(fast.detailedSummary, "用时 7.3s（调用 1.8s · 思考 5.2s）")
        }
        expectEqual(cliCall.addingRecognition(nil), cliCall)
        expectEqual(cliCall.addingRecognition(0), cliCall)

        // Live summary after recognition finished: recognition stays fixed, CLI call counted separately.
        AppLocalization.withResolvedLanguage(.zhHans) {
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 47.5, invocationSeconds: nil, isCLI: true, recognitionSeconds: 45),
                "47s（识别 45.0s · 调用 2s）"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 52.3, invocationSeconds: 1.8, isCLI: true, recognitionSeconds: 45),
                "52s（识别 45.0s · 调用 1.8s · 思考 5s）"
            )
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 31.4, invocationSeconds: nil, isCLI: false, recognitionSeconds: 30),
                "31s（含识别 30.0s）"
            )
            // Cached recognition keeps the original compact live text.
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 2.5, invocationSeconds: nil, isCLI: true, recognitionSeconds: 0.2),
                "调用 2s"
            )
            expectEqual(LocalAgentTiming.liveRecognitionSummary(elapsedSeconds: 12.7), "识别 12s")
            expectEqual(LocalAgentTiming.recognitionStatusText, "正在识别文字…")
        }
        AppLocalization.withResolvedLanguage(.en) {
            expectEqual(
                LocalAgentTiming.liveSummary(totalSeconds: 52.3, invocationSeconds: 1.8, isCLI: true, recognitionSeconds: 45),
                "52s (OCR 45.0s · CLI 1.8s · Model 5s)"
            )
            expectEqual(LocalAgentTiming.liveRecognitionSummary(elapsedSeconds: 4), "OCR 4s")
            expectEqual(LocalAgentTiming.recognitionStatusText, "Recognizing text…")
        }

        // Recognition longer than the reported total is clamped instead of producing negative call time.
        let clamped = LocalAgentTiming(totalSeconds: 2, invocationSeconds: 1, thinkingSeconds: 1, recognitionSeconds: 5)
        expectEqual(clamped.recognitionSeconds, 2)
        expectEqual(clamped.invocationSeconds, 0)
        expectEqual(clamped.thinkingSeconds, 0)
    }
}

// MARK: - 共用排序

extension PastePlusCoreBehaviorTests {
    /// 全工程共用的 `stableSorted` 必须和标准库的 `sorted(by:)` 逐项一致，包括相等元素的先后。
    private static func stableSortedMatchesStandardSort() {
        struct Row: Equatable {
            let key: Int
            let tag: Int
        }

        for count in [0, 1, 2, 3, 31, 32, 33, 64, 65, 500] {
            let scattered = (0..<count).map { Row(key: ($0 * 7_919) % 23, tag: $0) }
            let inputs = [
                scattered,
                scattered.sorted { $0.key < $1.key },
                scattered.sorted { $0.key > $1.key },
                (0..<count).map { Row(key: 0, tag: $0) },
            ]
            for input in inputs {
                expectEqual(
                    input.stableSorted { $0.key < $1.key },
                    input.sorted { $0.key < $1.key },
                    "升序结果应与标准排序一致（\(count) 项）"
                )
                expectEqual(
                    input.stableSorted { $0.key > $1.key },
                    input.sorted { $0.key > $1.key },
                    "降序结果应与标准排序一致（\(count) 项）"
                )
            }
        }

        let ties = [Row(key: 2, tag: 0), Row(key: 1, tag: 1), Row(key: 2, tag: 2), Row(key: 1, tag: 3)]
        expectEqual(ties.stableSorted { $0.key < $1.key }.map(\.tag), [1, 3, 0, 2], "相等元素应保持原来的先后")

        // 字典、集合切片等非数组来源也要可用。
        let counts = ["b": 2, "a": 2, "c": 5]
        let ranked = counts.stableSorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        expectEqual(ranked.map(\.key), ["c", "a", "b"], "字典条目应按给定规则排序")
    }
}
