// LockTabToday — 顶部抽屉「今日速览」页
//
// 汇集：
//   · 天气微卡（图标、气温、体感、湿度、风速、两小时降水预报）
//   · 农历 / 节假日倒计时 + 即将到来的提醒（Reminder）
//   · 待办清单（星标置顶，锁屏内即可直接点击勾选完成 Todo.toggle）

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property bool narrow: false
    signal focusWanted()

    readonly property var openTodos: {
        void Todo.revision
        const src = Todo.items || []
        const starred = []
        const rest = []
        for (let i = 0; i < src.length; i++) {
            const it = src[i]
            if (!it || it.done)
                continue
            if (it.starred)
                starred.push(it)
            else
                rest.push(it)
        }
        return starred.concat(rest)
    }

    readonly property var upcomingReminders: {
        void Reminder.revision
        const src = (Reminder.items || []).slice(0)
        src.sort((a, b) => (Number(a.nextAt) || 0) - (Number(b.nextAt) || 0))
        return src.length > 3 ? src.slice(0, 3) : src
    }

    readonly property string holidayBadge: {
        const h = Calendar.nextHoliday
        if (!h || !h.name)
            return ""
        return h.daysAway <= 0 ? (h.name + "假期中") : ("距" + h.name + "还有 " + h.daysAway + " 天")
    }

    implicitHeight: narrow
        ? Math.min(360, mainGrid.implicitHeight)
        : Math.max(248, Math.min(340, Math.max(leftCol.implicitHeight, todoPane.implicitHeight)))

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainGrid.implicitHeight
        clip: true
        interactive: contentHeight > height + 2
        boundsBehavior: Flickable.StopAtBounds

        Grid {
            id: mainGrid
            width: parent.width
            columns: root.narrow ? 1 : 2
            spacing: Size.spacing.md

            // ---- 左栏：天气 + 农历提醒 ----
            Column {
                id: leftCol
                width: root.narrow ? mainGrid.width : Math.round(mainGrid.width * 0.46)
                spacing: Size.spacing.md

                // 天气卡
                Rectangle {
                    width: parent.width
                    height: weatherCol.implicitHeight + 24
                    radius: Size.rounding.lg
                    color: root.theme.glassItemBg
                    border.width: 1
                    border.color: root.theme.glassBorderSoft

                    Column {
                        id: weatherCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: Size.spacing.sm

                        Row {
                            width: parent.width
                            spacing: Size.spacing.sm
                            visible: Weather.ready

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 42
                                height: 42
                                source: Weather.iconSource
                                sourceSize: Qt.size(84, 84)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2
                                Row {
                                    spacing: Size.spacing.xs
                                    Text {
                                        id: tempText
                                        text: Weather.tempText
                                        color: root.theme.ink
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.fontSize.headlineMedium
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        anchors.baseline: tempText.baseline
                                        text: Weather.weatherText
                                        color: root.theme.accentBright
                                        font.family: Size.fontSans
                                        font.pixelSize: Size.fontSize.bodySmall
                                    }
                                }
                                Text {
                                    text: (Weather.locationName || "当前位置")
                                        + " · 体感 " + Weather.feelsText
                                        + " · 湿度 " + Weather.humidityText
                                    color: root.theme.inkDim
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelSmall
                                    elide: Text.ElideRight
                                    width: Math.max(120, weatherCol.width - 54)
                                }
                            }
                        }

                        Text {
                            visible: Weather.ready && Weather.rainSoonText.length > 0
                            width: parent.width
                            text: (Weather.rainingSoon ? "☂ " : "✦ ") + Weather.rainSoonText
                                + (Weather.windText !== "--" ? (" · " + Weather.windDirText + "风 " + Weather.windText) : "")
                            color: Weather.rainingSoon ? root.theme.accentSecondaryBright : root.theme.inkFaint
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: !Weather.ready
                            text: "天气数据尚未就绪"
                            color: root.theme.inkFaint
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.bodySmall
                        }
                    }
                }

                // 农历假期 + 提醒卡
                Rectangle {
                    width: parent.width
                    height: calCol.implicitHeight + 24
                    radius: Size.rounding.lg
                    color: root.theme.glassItemBg
                    border.width: 1
                    border.color: root.theme.glassBorderSoft

                    Column {
                        id: calCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: Size.spacing.sm

                        Row {
                            width: parent.width
                            spacing: Size.spacing.xs
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "calendar_today"
                                font.family: Size.fontIcon
                                font.pixelSize: Size.iconSize.md
                                color: root.theme.accentBright
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Calendar.todayLunar.length > 0 ? ("农历" + Calendar.todayLunar) : "今日日历"
                                color: root.theme.ink
                                font.family: Size.fontSans
                                font.pixelSize: Size.fontSize.labelLarge
                                font.weight: Font.Medium
                            }
                        }

                        Text {
                            visible: root.holidayBadge.length > 0
                            text: root.holidayBadge
                            color: root.theme.accentSecondaryBright
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelMedium
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: root.theme.glassBorderSoft
                        }

                        // 即将到来的提醒
                        Row {
                            spacing: Size.spacing.xs
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "alarm"
                                font.family: Size.fontIcon
                                font.pixelSize: Size.iconSize.sm
                                color: root.theme.inkDim
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.upcomingReminders.length > 0
                                    ? ("近期提醒 (" + Reminder.count + ")")
                                    : "暂无待响提醒"
                                color: root.theme.inkDim
                                font.family: Size.fontSans
                                font.pixelSize: Size.fontSize.labelMedium
                            }
                        }

                        Repeater {
                            model: root.upcomingReminders
                            delegate: Row {
                                required property var modelData
                                width: calCol.width
                                spacing: Size.spacing.sm

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.at || Reminder.hhmmOf(modelData.nextAt)
                                    color: root.theme.accentBright
                                    font.family: Size.fontMono
                                    font.pixelSize: Size.fontSize.labelMedium
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    width: parent.width - 52
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.title || "提醒"
                                    color: root.theme.ink
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.bodySmall
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
            }

            // ---- 右栏：可勾选待办清单 ----
            Rectangle {
                id: todoPane
                width: root.narrow ? mainGrid.width : Math.round(mainGrid.width - leftCol.width - Size.spacing.md)
                height: root.narrow ? Math.min(220, todoInner.implicitHeight + 24) : Math.max(leftCol.implicitHeight, 240)
                implicitHeight: todoInner.implicitHeight + 24
                radius: Size.rounding.lg
                color: root.theme.glassItemBg
                border.width: 1
                border.color: root.theme.glassBorderSoft
                clip: true

                Column {
                    id: todoInner
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: Size.spacing.sm

                    Row {
                        width: parent.width
                        spacing: Size.spacing.xs
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "check_circle"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.md
                            color: root.theme.accentBright
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "待办事项"
                            color: root.theme.ink
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelLarge
                            font.weight: Font.DemiBold
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.openTodos.length > 0 ? ("(" + root.openTodos.length + ")") : ""
                            color: root.theme.inkFaint
                            font.family: Size.fontMono
                            font.pixelSize: Size.fontSize.labelSmall
                        }
                    }

                    Text {
                        visible: root.openTodos.length === 0
                        text: "今日待办已全部清空 ✦"
                        color: root.theme.inkDim
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.bodySmall
                        topPadding: Size.spacing.lg
                    }

                    Flickable {
                        visible: root.openTodos.length > 0
                        width: parent.width
                        height: Math.max(80, parent.height - 32)
                        contentWidth: width
                        contentHeight: todoListCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: todoListCol
                            width: parent.width
                            spacing: Size.spacing.xs

                            Repeater {
                                model: root.openTodos
                                delegate: Rectangle {
                                    id: todoRow
                                    required property var modelData

                                    width: todoListCol.width
                                    height: rowContent.implicitHeight + 14
                                    radius: Size.rounding.sm
                                    color: tma.containsMouse ? root.theme.glassItemHover : "transparent"
                                    Behavior on color { CAnim {} }

                                    Row {
                                        id: rowContent
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        spacing: Size.spacing.sm

                                        Rectangle {
                                            width: 16
                                            height: 16
                                            radius: 4
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: "transparent"
                                            border.width: 1.5
                                            border.color: tma.containsMouse
                                                ? root.theme.accentBright
                                                : root.theme.inkFaint
                                            Behavior on border.color { CAnim {} }
                                        }

                                        Column {
                                            width: parent.width - 26
                                            spacing: 1
                                            Text {
                                                width: parent.width
                                                text: todoRow.modelData.text || ""
                                                color: root.theme.ink
                                                font.family: Size.fontSans
                                                font.pixelSize: Size.fontSize.bodySmall
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                visible: !!(todoRow.modelData.starred || (todoRow.modelData.tag || "").length > 0)
                                                text: (todoRow.modelData.starred ? "★ 重要  " : "") + (todoRow.modelData.tag || "")
                                                color: todoRow.modelData.starred ? root.theme.accentSecondaryBright : root.theme.inkFaint
                                                font.family: Size.fontSans
                                                font.pixelSize: Size.fontSize.labelSmall
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: tma
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (todoRow.modelData.id)
                                                Todo.toggle(todoRow.modelData.id)
                                            root.focusWanted()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
