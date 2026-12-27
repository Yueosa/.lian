// AppSearchCard — A 的第二个容器：搜索框（三拍里最后弹进那条缝的那张）
// 容器卡：背景/圆角/耳朵由宿主 RailContainer 提供，本卡只装内容
//
// 键盘的落点在这里，方向键却要驱动**另一张卡**的列表，所以选择态放在共享状态
// 里（见 Launcher.appState）。键位照搬旧 AppPage：
//   ↑↓ 移动   ←→ 翻页   Enter 启动   Esc 关（不在这里接，交给 RailPage 冒泡）
// 左右键给了翻页就意味着文本光标不能用方向键挪 —— 旧 A 就是这么定的，照旧。
//
// 输入框从开窗那一拍就存在（容器的 Loader 是同步的，只是被裁切框藏着），
// 所以三拍还没播完就打字也不会丢字。

import QtQuick
import QtQuick.Layouts
import qs.data.state

Item {
    id: root

    anchors.fill: parent

    // 指向 Launcher.appState
    property QtObject sharedState

    implicitHeight: root.sharedState ? root.sharedState.searchH : 48

    // 吃掉点击，避免穿透到 RailPage 那层「点空白关闭」；顺手把焦点抓回输入框
    MouseArea {
        anchors.fill: parent
        onClicked: input.forceActiveFocus()
    }

    // 夜航搜索胶囊（对齐 YukiLog 搜索工作台内嵌槽 + 聚焦主副双色微光边）
    Rectangle {
        anchors.fill: parent
        anchors.margins: 6
        radius: Size.rounding.full
        color: ThemeColors.night.surfaceSlot
        border.width: 1
        border.color: input.activeFocus ? ThemeColors.night.borderAccent : ThemeColors.night.border
        Behavior on color { CAnim {} }
        Behavior on border.color { CAnim {} }

        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: 1
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(0, parent.width * 0.52)
            height: 1
            opacity: input.activeFocus ? 0.78 : 0.0
            Behavior on opacity { Anim { type: Anim.Effects } }
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.34; color: ThemeColors.night.hairlineStart }
                GradientStop { position: 0.66; color: ThemeColors.night.hairlineEnd }
                GradientStop { position: 1.0;  color: Qt.rgba(1, 1, 1, 0) }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 12
            spacing: Size.spacing.sm

            Text {
                text: "search"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.lg
                color: input.activeFocus ? ThemeColors.primary : ThemeColors.textMuted
                Behavior on color { CAnim {} }
            }

            TextInput {
                id: input
                Layout.fillWidth: true
                color: ThemeColors.text
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.bodyMedium
                selectionColor: ThemeColors.primary
                selectedTextColor: ThemeColors.primaryText
                clip: true

                focus: true

                Component.onCompleted: Qt.callLater(input.forceActiveFocus)

                Connections {
                    target: root.sharedState
                    function onFocusTickChanged() { Qt.callLater(input.forceActiveFocus) }
                }

                text: root.sharedState ? root.sharedState.query : ""
                onTextEdited: root.sharedState.setQuery(text)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "搜索应用..."
                    color: ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodyMedium
                    visible: input.text.length === 0
                }

                Keys.onReturnPressed: (event) => { root.sharedState.run(); event.accepted = true }
                Keys.onEnterPressed: (event) => { root.sharedState.run(); event.accepted = true }
                Keys.onUpPressed: (event) => { root.sharedState.move(-1); event.accepted = true }
                Keys.onDownPressed: (event) => { root.sharedState.move(1); event.accepted = true }
                Keys.onLeftPressed: (event) => { root.sharedState.pageBy(-1); event.accepted = true }
                Keys.onRightPressed: (event) => { root.sharedState.pageBy(1); event.accepted = true }
            }

            Rectangle {
                visible: root.sharedState.count > 0
                implicitWidth: countTxt.implicitWidth + 12
                implicitHeight: 20
                radius: Size.rounding.full
                color: ThemeColors.night.surface
                border.width: 1
                border.color: ThemeColors.night.border

                Text {
                    id: countTxt
                    anchors.centerIn: parent
                    text: root.sharedState.count + " 个"
                    color: ThemeColors.textMuted
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                }
            }

            Text {
                text: "close"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.sm
                color: ThemeColors.textMuted
                visible: input.text.length > 0

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.sharedState.setQuery("")
                }
            }
        }
    }
}
