// SPDX-License-Identifier: GPL-3.0-or-later
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Controls.Material
import Fk

// Adds download rows to the original left-hand ListView. The page owns all
// installed/enabled rows, priority controls, search and navigation.
Item {
  id: entry
  required property Item managerPage
  required property var client
  readonly property string requestId:client.requestId
  readonly property string operation:client.operation
  readonly property string installing:client.installing
  readonly property string status:client.status
  readonly property var packs:client.packs
  property var availableView: null
  property var searchField: null
  property var enabledModel: null
  property bool showCommunity: false
  property int communityPage: 0
  property string communityCategory: ""
  readonly property int communityPageSize: 12
  readonly property string keyword: searchField ? searchField.text.trim().toLowerCase() : ""
  readonly property var categories: ["全部分类", ...Array.from(new Set((client.communityPacks || []).map(pack => pack.category))).sort()]
  readonly property var installedTitles: {
    const titles = Object.create(null);
    for (const pack of (client.communityPacks || []).concat(packs)) titles[pack.id] = pack.title;
    return titles;
  }
  readonly property var matches: {
    const present = new Set(managerPage.fullAvailableList.concat(managerPage.fullEnabledList));
    const rows = showCommunity ? (client.communityPacks || []) : packs;
    return rows.filter(pack => !present.has(pack.id) &&
      (!showCommunity || !communityCategory || pack.category === communityCategory) &&
      (!keyword || (pack.title + pack.version).toLowerCase().includes(keyword)));
  }
  readonly property int pageCount: Math.max(1, Math.ceil(matches.length / communityPageSize))
  readonly property var offers: showCommunity
    ? matches.slice(communityPage * communityPageSize, (communityPage + 1) * communityPageSize) : matches
  onKeywordChanged: communityPage = 0
  onPageCountChanged: communityPage = Math.min(communityPage, pageCount - 1)
  onInstalledTitlesChanged: if (managerPage && "communityPackTitles" in managerPage) {
    managerPage.communityPackTitles = installedTitles;
    managerPage.rebuildListModels();
  }

  function attach() {
    const views = [];
    function walk(item) {
      if (!item || item === entry) return;
      if (typeof item.positionViewAtIndex === "function" && "header" in item && "delegate" in item)
        views.push(item);
      if ("placeholderText" in item && "text" in item) searchField = item;
      if ("text" in item && (item.text === "保存" || item.text === "Save") &&
          item.parent && item.parent.parent === managerPage) item.parent.visible = false;
      for (const child of item.children || []) walk(child);
    }
    walk(managerPage);
    views.sort((a, b) => a.mapToItem(managerPage, 0, 0).x - b.mapToItem(managerPage, 0, 0).x);
    if (views.length !== 2) { console.warn("[ResourcePacks] Unsupported manager layout"); return; }
    availableView = views[0];
    // Preserve the stock two-column layout, but anchor its top below the
    // actual toolbar height rather than the stock fixed 60px top margin.
    const leftBox = views[0].parent && views[0].parent.parent;
    const rightBox = views[1].parent && views[1].parent.parent;
    const columns = leftBox && leftBox.parent;
    const toolbar = Array.from(managerPage.children || []).find(c => String(c).indexOf("ToolBar_QMLTYPE") === 0);
    if (toolbar) styleToolbar(toolbar);
    if (toolbar && columns && rightBox && rightBox.parent === columns && "spacing" in columns) {
      columns.anchors.verticalCenter = undefined;
      columns.anchors.topMargin = Qt.binding(() => toolbar.height + 20);
      columns.anchors.bottomMargin = 24;
      for (const box of [leftBox, rightBox]) {
        box.Layout.minimumHeight = 0;
        box.Layout.preferredHeight = 420;
        box.Layout.fillHeight = true;
      }
    }
    availableView.header = downloadRows;
    availableView.footer = availableCount;
    availableView.delegate = installedAvailableRow;
    availableView.clip = true;
    enabledModel = views[1].model;
    views[1].delegate = enabledRow;
    views[1].clip = true;
    syncCatalog();
    Qt.callLater(saveEnabled);
    // The bundled, pinned catalog is already usable. Do not turn every row
    // grey while waiting for an unnecessary network request on page entry.
    if (!client.packs.length && !client.requestId) request("catalog", "");
  }
  Component.onCompleted: Qt.callLater(attach)
  Component.onDestruction: if (availableView) availableView.header = null

  Component {
    id: toolbarBackground
    Rectangle {
      gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: "#193842" }
        GradientStop { position: 0.55; color: "#244651" }
        GradientStop { position: 1; color: "#182f39" }
      }
      Rectangle { anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; height: 1; color: "#a99159"; opacity: 0.75 }
    }
  }
  Component {
    id: searchBackground
    Rectangle {
      implicitWidth: 220
      implicitHeight: 44
      radius: 9
      color: "#16ffffff"
      border.width: 1
      border.color: entry.searchField && entry.searchField.activeFocus ? "#d2bb7b" : "#6083979b"
    }
  }
  function styleToolbar(toolbar) {
    toolbar.Material.theme = Material.Dark;
    toolbar.Material.accent = "#ddc487";
    toolbar.implicitHeight = 64;
    toolbar.background = toolbarBackground.createObject(toolbar);
    const pending = Array.from(toolbar.children || []);
    while (pending.length) {
      const item = pending.pop();
      if (!item) continue;
      if (item === searchField) {
        item.background = searchBackground.createObject(item);
        item.color = "#f2eadb";
        item.placeholderTextColor = "#bed0cf";
        item.font.pixelSize = 15;
        item.leftPadding = 12;
        item.rightPadding = 12;
        item.topPadding = 10;
        item.bottomPadding = 10;
      } else if ("text" in item && "font" in item && String(item).indexOf("Label_QMLTYPE") === 0) {
        item.color = "#f2e5cb";
        item.font.pixelSize = 18;
        item.font.bold = true;
        item.font.letterSpacing = 1;
      }
      if ("clicked" in item && "icon" in item) {
        item.icon.color = "#e1c98e";
        if (item.text === "撤销更改" || item.text === "Undo Changes") {
          item.text = "刷新";
          item.clicked.connect(function() {
            if (!entry.requestId) entry.request(entry.showCommunity ? "communityCatalog" : "catalog", "");
          });
        }
      }
      if (item.children) pending.push(...Array.from(item.children));
    }
  }

  function saveEnabled() {
    const list = managerPage.fullEnabledList.slice();
    if (JSON.stringify(Config.enabledResourcePacks || []) !== JSON.stringify(list)) {
      Config.enabledResourcePacks = list;
      Config.saveConf();
    }
    managerPage.currentEnabled = list.slice();
  }
  Connections {
    target: entry.enabledModel
    function onCountChanged() { Qt.callLater(entry.saveEnabled); }
  }

  Component {
    id: installedAvailableRow
    ItemDelegate {
      id: localEntry
      required property string name
      width: ListView.view ? ListView.view.width : 0
      height: 64
      enabled: !entry.client.mutating
      onClicked: entry.managerPage.enablePack(name)
      contentItem: RowLayout {
        spacing: 6
        Image {
          source: Cpp.path + "/resource_pak/" + localEntry.name + "/icon.png"
          Layout.preferredWidth: 36
          Layout.preferredHeight: 36
          sourceSize: Qt.size(72, 72)
          asynchronous: true
          fillMode: Image.PreserveAspectFit
        }
        Label {
          text: entry.installedTitles[localEntry.name] || localEntry.name
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          font.bold: true
          elide: Text.ElideRight
        }
        ToolButton {
          text: "删除"
          font.pixelSize: 16
          implicitWidth: 62
          implicitHeight: 48
          onClicked: entry.request("uninstall", localEntry.name)
        }
      }
    }
  }

  Component {
    id: enabledRow
    ItemDelegate {
      id: enabledEntry
      required property string name
      readonly property var enabledOrder: Config.enabledResourcePacks || []
      readonly property int priority: enabledOrder.indexOf(name)
      width: ListView.view ? ListView.view.width : 0
      height: 64
      contentItem: RowLayout {
        spacing: 4
        Image {
          source: Cpp.path + "/resource_pak/" + enabledEntry.name + "/icon.png"
          Layout.preferredWidth: 36
          Layout.preferredHeight: 36
          sourceSize: Qt.size(72, 72)
          asynchronous: true
          fillMode: Image.PreserveAspectFit
        }
        Label {
          text: entry.installedTitles[enabledEntry.name] || enabledEntry.name
          font.bold: true
          font.pixelSize: 15
          elide: Text.ElideRight
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          ToolTip.visible: pointer.hovered
          ToolTip.text: enabledEntry.name
          HoverHandler { id: pointer }
        }
        ToolButton {
          text: "↑"
          font.pixelSize: 24
          implicitWidth: 48
          implicitHeight: 48
          enabled: enabledEntry.priority > 0
          onClicked: entry.managerPage.moveEnabledUp(enabledEntry.name)
          onPressAndHold: entry.managerPage.moveEnabledToTop(enabledEntry.name)
        }
        ToolButton {
          text: "↓"
          font.pixelSize: 24
          implicitWidth: 48
          implicitHeight: 48
          enabled: enabledEntry.priority >= 0 && enabledEntry.priority < enabledEntry.enabledOrder.length - 1
          onClicked: entry.managerPage.moveEnabledDown(enabledEntry.name)
          onPressAndHold: entry.managerPage.moveEnabledToBottom(enabledEntry.name)
        }
        ToolButton {
          text: "×"
          font.pixelSize: 24
          implicitWidth: 48
          implicitHeight: 48
          onClicked: entry.managerPage.disablePack(enabledEntry.name)
        }
      }
    }
  }

  Component {
    id: availableCount
    Label {
      width: ListView.view ? ListView.view.width : 0
      text: "本地可用 %1 个 · %2 个可用".arg(entry.availableView ? entry.availableView.count : 0).arg(entry.matches.length)
      wrapMode: Text.WordWrap
    }
  }

  Component {
    id: downloadRows
    Column {
      width: ListView.view ? ListView.view.width : 0
      spacing: 4
      RowLayout {
        width: parent.width
        TabBar {
          id: catalogTabs
          objectName: "resourceCatalogTabs"
          Layout.fillWidth: true
          enabled: !entry.client.mutating && !entry.requestId
          currentIndex: entry.showCommunity ? 1 : 0
          onCurrentIndexChanged: {
            entry.showCommunity = currentIndex === 1;
            entry.communityPage = 0;
            if (entry.showCommunity && !entry.client.communityPacks.length && !entry.requestId)
              entry.request("communityCatalog", "");
          }
          TabButton { text: "常用资源" }
          TabButton { text: "社区资源" }
        }
      }
      RowLayout {
        visible: entry.showCommunity
        width: parent.width
        ComboBox {
          objectName: "communityCategory"
          Layout.fillWidth: true
          model: entry.categories
          onActivated: function(index) {
            entry.communityCategory = index > 0 ? currentText : "";
            entry.communityPage = 0;
          }
        }
        ToolButton {
          objectName: "communityPreviousPage"
          text: "‹"
          enabled: entry.communityPage > 0
          onClicked: --entry.communityPage
          Accessible.name: "社区资源上一页"
        }
        Label { text: "%1 / %2".arg(entry.communityPage + 1).arg(entry.pageCount) }
        ToolButton {
          objectName: "communityNextPage"
          text: "›"
          enabled: entry.communityPage + 1 < entry.pageCount
          onClicked: ++entry.communityPage
          Accessible.name: "社区资源下一页"
        }
      }
      Repeater {
        model: entry.offers
        delegate: ItemDelegate {
          required property var modelData
          objectName: "resourcePackOffer_" + modelData.id
          width: parent ? parent.width : 0
          height: 64
          enabled: !entry.client.mutating
          contentItem: RowLayout {
            spacing: 10
            Label { text: "↓"; font.pixelSize: 24; Layout.preferredWidth: 36; horizontalAlignment: Text.AlignHCenter }
            ColumnLayout {
              Layout.fillWidth: true
              spacing: 1
              Label { text: modelData.title; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
              Label {
                text: entry.client.queuedPack === modelData.id ? "正在准备下载…" : entry.installing === modelData.id && entry.operation === "install" && entry.requestId !== "" ? "正在下载并校验…" : modelData.version + " · " + entry.downloadSize(modelData.bytes) + " · 下载并启用"
                elide: Text.ElideRight
                font.pixelSize: 12
                Layout.fillWidth: true
              }
            }
          }
          onClicked: entry.request("install", modelData.id, modelData.catalog)
        }
      }
      Label {
        width: parent ? parent.width : 0
        visible: entry.status !== ""
        text: entry.status
        wrapMode: Text.WordWrap
      }
      ToolButton {
        visible:entry.requestId!=="" && entry.operation==="install"
        text:entry.client.cancelling?"正在取消…":"取消下载"
        enabled:!entry.client.cancelling
        onClicked:entry.client.cancel()
      }
      ToolButton {
        visible: entry.requestId === "" && entry.status !== ""
        text: "重试"
        onClicked: entry.request(entry.operation,entry.installing,entry.client.installCatalog)
      }
    }
  }
  function downloadSize(bytes) {
    return bytes < 1048576 ? Math.max(1, Math.ceil(bytes / 1024)) + " KB" : (bytes / 1048576).toFixed(1) + " MB";
  }
  function request(action,pack,catalog){client.request(action,pack,catalog);}
  function syncCatalog() {
    const retired=["轻特效v1-20261119-1","轻特效v1-20261119-2","轻特效v1-20261120-3"];
    managerPage.fullAvailableList=managerPage.fullAvailableList.filter(name=>!retired.includes(name));
    managerPage.fullEnabledList=managerPage.fullEnabledList.filter(name=>!retired.includes(name));
    managerPage.rebuildListModels();
  }
  function syncInstalled(pack) {
    const page=managerPage;
    page.fullAvailableList=page.fullAvailableList.filter(name=>name!==pack);
    if(!page.fullEnabledList.includes(pack))page.fullEnabledList=[pack].concat(page.fullEnabledList);
    page.rebuildListModels();
  }
  Connections {
    target:entry.client
    function onInstalled(pack){entry.syncInstalled(pack);}
    function onRemoved(pack){entry.managerPage.fullAvailableList=entry.managerPage.fullAvailableList.filter(name=>name!==pack);entry.managerPage.rebuildListModels();}
    function onPacksChanged(){
      entry.syncCatalog();
    }
  }
}
