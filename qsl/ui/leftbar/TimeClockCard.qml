// TimeClockCard — 时间圆盘 / 日期 / 问候 / 一言（TimePage 上半拆出的容器卡）
// 显示按分钟节流（环/文案不跟秒钟抖）；一言取自 Hitokoto 服务，本卡销毁时收请求
//
// 容器卡：背景/圆角由宿主 RailContainer 提供，本卡只装内容
// 性能：无会话列表；Shape 双环；无常驻秒级 UI 重绘

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import qs.Components
import qs.data.service
import qs.data.state

Item {
    id: root

    // 宽度跟随宿主容器（RailPage 按页给宽），不写死
    anchors.fill: parent
    implicitHeight: mainCol.implicitHeight + 32   // 上下各 16 留白

    // 工具页用：非「时间」组时自报空、容器收回让位（占位协议）。
    // 默认 true；Leftbar 装配处按 toolState.groupId 覆盖
    property bool hasContent: true

    // 环与问候只跟「分钟」走，避免 Time 每秒通知带动 PathAngleArc 重算
    property var now: Time.rawDate
    property int _minuteKey: -1

    readonly property var weekdays: ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    function pad(n) {
        return n < 10 ? "0" + n : "" + n
    }

    function hhmm(d) {
        if (!d)
            return "--:--"
        return pad(d.getHours()) + ":" + pad(d.getMinutes())
    }

    function todayProgress(d) {
        if (!d)
            return 0
        return (d.getHours() * 60 + d.getMinutes()) / (24 * 60)
    }

    function greet(d) {
        if (!d)
            return ""
        const h = d.getHours()
        if (h < 5)
            return "夜深了"
        if (h < 9)
            return "早安"
        if (h < 12)
            return "上午好"
        if (h < 14)
            return "中午好"
        if (h < 18)
            return "下午好"
        if (h < 22)
            return "晚上好"
        return "夜安"
    }

    function subline(d) {
        if (!d)
            return ""
        const h = d.getHours()
        if (h < 5)
            return "灵感也该歇会儿啦"
        if (h < 9)
            return "今天也想和你聊聊"
        if (h < 12)
            return "需要我帮你理理思路吗？"
        if (h < 14)
            return "记得吃饭哦"
        if (h < 18)
            return "来点咖啡，再来点代码？"
        if (h < 22)
            return "今天辛苦啦"
        return "夜里也陪你写代码"
    }

    function syncClock() {
        const d = Time.rawDate
        if (!d)
            return
        const key = d.getHours() * 60 + d.getMinutes()
        if (key === root._minuteKey)
            return
        root._minuteKey = key
        root.now = d
    }

    function refresh() {
        syncClock()
        Hitokoto.refresh()
    }

    Connections {
        target: Time
        function onRawDateChanged() { root.syncClock() }
    }

    Component.onCompleted: refresh()
    // 卡片没了就别让请求挂着——单例活得比卡片久，不主动收它不会自己停
    Component.onDestruction: Hitokoto.abort()

    ColumnLayout {
        id: mainCol
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: 16
        width: Math.min(parent.width - 32, 380)
        spacing: Size.spacing.md

        Item {
            id: clockBox
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 200
            Layout.preferredHeight: 200

            readonly property real progress: root.todayProgress(root.now)

            Shape {
                anchors.fill: parent
                antialiasing: true
                ShapePath {
                    strokeColor: ThemeColors.withAlpha(ThemeColors.textMuted, 0.20)
                    strokeWidth: 8
                    fillColor: "transparent"
                    capStyle: ShapePath.FlatCap
                    startX: 100
                    startY: 12
                    PathAngleArc {
                        centerX: 100
                        centerY: 100
                        radiusX: 88
                        radiusY: 88
                        startAngle: -90
                        sweepAngle: 360
                    }
                }
            }
            Shape {
                anchors.fill: parent
                antialiasing: true
                ShapePath {
                    strokeColor: ThemeColors.primary
                    strokeWidth: 8
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    startX: 100
                    startY: 12
                    PathAngleArc {
                        centerX: 100
                        centerY: 100
                        radiusX: 88
                        radiusY: 88
                        startAngle: -90
                        sweepAngle: 360 * clockBox.progress
                    }
                }
            }

            // 内圈淡副色星轨环（呼应夜航双色质感，无常驻动画）
            Shape {
                anchors.fill: parent
                antialiasing: true
                ShapePath {
                    strokeColor: ThemeColors.withAlpha(ThemeColors.tertiary, 0.22)
                    strokeWidth: 2
                    fillColor: "transparent"
                    capStyle: ShapePath.FlatCap
                    startX: 100
                    startY: 26
                    PathAngleArc {
                        centerX: 100
                        centerY: 100
                        radiusX: 74
                        radiusY: 74
                        startAngle: -90
                        sweepAngle: 360
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 2
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.hhmm(root.now)
                    font.family: Size.fontMono
                    font.pixelSize: 38
                    font.weight: Font.Bold
                    color: ThemeColors.text
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Math.floor(clockBox.progress * 100) + "% of today"
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                    color: ThemeColors.tertiary
                    opacity: 0.85
                }
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Size.spacing.md

            Text {
                text: root.now ? root.now.getDate() : "-"
                font.family: Size.fontDisplay
                font.pixelSize: Size.fontSize.displayMedium
                font.weight: Font.Medium
                color: ThemeColors.primary
            }
            ColumnLayout {
                spacing: 0
                Text {
                    text: root.now
                        ? ((root.now.getMonth() + 1) + " 月  ·  " + root.now.getFullYear())
                        : ""
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodySmall
                    color: ThemeColors.text
                }
                Text {
                    text: root.now
                        ? (root.weekdays[root.now.getDay()] + "  ·  " + root.greet(root.now))
                        : ""
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodySmall
                    color: ThemeColors.textMuted
                }
            }
        }

        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.subline(root.now)
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.bodySmall
            color: ThemeColors.textMuted
            opacity: 0.85
        }

        QslCard {
            Layout.fillWidth: true
            // 固定高度：一言是 XHR 异步加载，高度随内容变会让整卡突然长高
            Layout.preferredHeight: 88
            hairline: true
            hovered: yiyanMa.containsMouse

            ColumnLayout {
                id: yiyanCol
                anchors.fill: parent
                anchors.margins: Size.spacing.md
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    text: Hitokoto.text.length > 0 ? ("「 " + Hitokoto.text + " 」") : "……"
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodySmall
                    color: ThemeColors.text
                    lineHeight: 1.4
                    elide: Text.ElideRight
                    maximumLineCount: 2
                }
                Text {
                    Layout.fillWidth: true
                    visible: Hitokoto.from.length > 0
                    text: "—— " + Hitokoto.from
                    horizontalAlignment: Text.AlignRight
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelSmall
                    color: ThemeColors.tertiary
                    opacity: 0.88
                }
            }

            MouseArea {
                id: yiyanMa
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                onClicked: root.refresh()
            }
        }

    }
}
