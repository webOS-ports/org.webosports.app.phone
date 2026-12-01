/*
 * Copyright (C) 2014 Roshan Gunasekara <roshan@mobileteck.com>
 * Copyright (C) 2016 Christophe Chapuis <chris.chapuis@gmail.com>
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>
 */

import QtQuick 2.0
import QtQuick.Layouts 1.2
import QtQuick.Controls.LuneOS 2.0

import LunaNext.Common 0.1
import LuneOS.Components 1.0
import LuneOS.Service 1.0

import "../services/PhoneNumberUtils.js" as PhoneNumberUtils
import "../services/TypeAhead.js" as TypeAhead

BasePage {
    id: historyPageId
    pageName: "History"

    // A list page is a flat grey: the gradient belongs to the call card.
    gradient: null
    color: appTheme.backgroundColor

    property alias historyModel: historyListViewModel.sourceModel

    /*
     * Typing filters the log, without putting the cursor in the field first.
     *
     * The page holds key focus, not the field: focus on a text field is what
     * raises the on-screen keyboard, and on a phone with keys of its own that
     * would cover the very list being filtered. Tapping the field still works
     * the ordinary way. See TypeAhead.js.
     */
    focus: true
    onVisibleChanged: if (visible) historyPageId.forceActiveFocus();
    Component.onCompleted: if (visible) historyPageId.forceActiveFocus();

    Keys.onPressed: (event) => {
        event.accepted = TypeAhead.handleKey(event, searchFieldInput);
    }

    /*
     * All / Missed, and the filter.
     *
     * Laid out against the edges of the page rather than centred at three
     * fixed widths. Those widths came to more than a Q25 is wide, and a
     * centred row that does not fit overflows at both ends at once: the
     * chooser ran off the left of the screen while the filter ran off the
     * right, with the rounded end of the pill somewhere past the bezel.
     *
     * The filter takes what the chooser leaves, because a field is as useful
     * short as it is long -- but not shorter than its own placeholder, so on
     * a narrow phone the chooser gives way first. See buttonWidth.
     */
    Item {
        id: allOrMissedRect

        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            leftMargin: Units.gu(0.8)
            rightMargin: Units.gu(0.8)
        }
        height: Units.gu(4)

        Row {
            id: allOrMissedChooser

            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height

            /**
             * The buttons share what the filter leaves them, up to 14 gu
             * each, and never less than "Missed" needs.
             *
             * They used to take (width - 8 gu) / 2 each, which on the
             * Galaxy A3 (38.6 gu wide) came to 14 gu apiece and left the
             * filter about 7.5 gu: less than its own padding and magnifier
             * (4.7 gu) plus "Filter" (3.9 gu in Prelude), so the
             * placeholder read "F...". The filter is given its minimum
             * first now. "Missed" is 5.7 gu in Prelude, so 8 gu holds it
             * with the button's padding.
             */
            readonly property real buttonWidth:
                Math.max(Units.gu(8),
                         Math.min(Units.gu(14),
                                  (allOrMissedRect.width - searchFieldInput.minimumWidth
                                   - searchFieldInput.anchors.leftMargin) / 2))

            RadioButton {
                text: "All"
                LuneOSRadioButton.useCollapsedLayout: true
                checked: true
                width: allOrMissedChooser.buttonWidth
                height: parent.height
            }
            RadioButton {
                id: buttonOnlyMissed
                objectName: "missedButton"
                text: "Missed"
                LuneOSRadioButton.useCollapsedLayout: true
                width: allOrMissedChooser.buttonWidth
                height: parent.height
            }
        }
        Binding {
            target: historyModel
            property: "showOnlyMissed"
            value: buttonOnlyMissed.checked
        }
        // The same white pill the Phone tab is searched with, rather than a
        // bare field with a Unicode magnifier in its placeholder.
        SearchField {
            appTheme: historyPageId.appTheme
            id: searchFieldInput
            objectName: "historyFilter"

            /// "Filter" whole, with room to type a few digits after it.
            readonly property real minimumWidth: Units.gu(12)

            anchors {
                left: allOrMissedChooser.right
                leftMargin: Units.gu(1.5)
                right: parent.right
                verticalCenter: parent.verticalCenter
            }

            placeholderText: qsTr("Filter")
        }
    }

    Connections {
        target: historyListViewModel.sourceModel
        function onCountChanged()
        {
            historyListViewModel._updateModel();
        }
    }
    ListModel {
        id: historyListViewModel
        property Db8Model sourceModel
        property string filter: searchFieldInput.text
        onFilterChanged: _updateModel();
        Component.onCompleted: _updateModel();

        // A call from a number that is not in Contacts has no name to search,
        // so the filter has to look at the number itself as well.
        function _matches(callGroup, needle) {
            var address = callGroup.recentcall_address;
            if (!address) return false;

            if (address.name && address.name.toLowerCase().indexOf(needle) >= 0)
                return true;

            var digits = needle.replace(/[^0-9+]/g, '');
            if (digits.length === 0) return false;

            return !!address.addr && String(address.addr).replace(/[^0-9+]/g, '').indexOf(digits) >= 0;
        }

        function _updateModel() {
            historyListViewModel.clear(); // we can do better
            if (!sourceModel) return;

            var needle = filter.toLowerCase();

            for(var i=0; i<sourceModel.count; ++i) {
                var eltSrc = sourceModel.get(i);
                if(filter.length === 0 || historyListViewModel._matches(eltSrc, needle))
                {
                    // Sections go by the local date, not the stored UTC day.
                    eltSrc.local_day = PhoneNumberUtils.localDayNumber(eltSrc.timestamp);
                    historyListViewModel.append(eltSrc);
                }
            }
        }
    }

    // The log sits in a bordered group box, as every list in the original does.
    Rectangle {
        anchors {
            top: allOrMissedRect.bottom
            topMargin: Units.gu(0.4)
            bottom: parent.bottom
            left: parent.left
            right: parent.right
            margins: appTheme.listMargin
        }
        color: appTheme.listBackgroundColor
        radius: appTheme.listBorderRadius
        border.color: appTheme.listBorderColor
        border.width: appTheme.listBorderWidth
        clip: true

        ListView {
            id: historyList

            anchors.fill: parent
            clip: true
            model: historyListViewModel

            section.property: "local_day"
            section.criteria: ViewSection.FullString

            // The day, in grey caps, with a dark rule running to the edge.
            section.delegate: Item {
                width: historyList.width
                height: Units.gu(2.8)

                Text {
                    id: sectionTextId

                    anchors {
                        left: parent.left
                        leftMargin: Units.gu(1.2)
                        bottom: parent.bottom
                        bottomMargin: Units.gu(0.3)
                    }
                    color: appTheme.listSecondaryTextColor
                    font.bold: true
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: FontUtils.sizeToPixels("small")

                    text: PhoneNumberUtils.formatRelativeDay(Number(section), Qt.locale())
                }

                Rectangle {
                    anchors {
                        left: sectionTextId.right
                        leftMargin: Units.gu(1)
                        right: parent.right
                        rightMargin: Units.gu(1.2)
                        verticalCenter: sectionTextId.verticalCenter
                    }
                    height: 1
                    color: appTheme.listBorderColor
                }
            }

            delegate: CallGroupDelegate {
                width: historyList.width
                historyModel: historyPageId.historyModel
                contacts: historyPageId.contacts
                dialHandler: historyPageId.dialHandler
                callTransports: historyPageId.callTransports
                appTheme: historyPageId.appTheme

                // The row before a day header must not draw a divider too.
                lastOfDay: (index + 1) >= historyListViewModel.count ||
                           historyListViewModel.get(index + 1).local_day !== model.local_day
            }

            Text {
                anchors.centerIn: parent
                visible: historyList.count === 0
                color: appTheme.listSecondaryTextColor
                font.pixelSize: FontUtils.sizeToPixels("medium")
                text: buttonOnlyMissed.checked ? qsTr("Your missed call history is empty")
                                               : qsTr("Your call history is empty")
            }
        }
    }
}
