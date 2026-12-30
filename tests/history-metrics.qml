    // Loaded only by tests/nested in its disposable UI copy.
    function scrollToEnd() { entries.positionViewAtEnd() }
    function testMetrics() {
        const first=entries.itemAtIndex(0)
        const result={
            historyList:rows.count>0, historyDetail:!!selected, historyCount:rows.count,
            historyCopied:!!copied && Quickshell.clipboardText==="Frozen lake. ".repeat(15)+"End.",
            historyReady:canInsert && rows.count>0 && !rows.get(0).delivery,
            historyInserted:rows.count>0 && rows.get(0).delivery==="sent" && !pending && !error,
            historyConfirm:!!confirmDelete, rowHeight:first?.height ?? 0,
            historyTwoLines:first?.previewFits() ?? false,
            historyScrollable:entries.contentHeight>entries.height,
            dismissX:dismiss.mapToItem(null,22,22).x, dismissY:dismiss.mapToItem(null,22,22).y
        }
        if (first) for (const key of ["first","copy","reuse","remove"]) {
            const point=first.point(key)
            result[key+"X"]=point.x
            result[key+"Y"]=point.y
        }
        return result
    }
