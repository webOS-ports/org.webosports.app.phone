/*
 * Copyright (C) 2026 Herman van Hazendonk <github.com@herrie.org>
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
import QtTest 1.2

import LunaNext.Common 0.1
import LuneOS.Service 1.0

import "../qml/views"
import "../qml/model"
import "../qml/services"

/*
 * The call log page has room for what it shows on the narrowest phone: a
 * phone number in a row, and the filter's placeholder in the header.
 *
 * On the Galaxy A3 (540 px at GridUnit 14, so 38.6 gu wide, which makes it
 * the narrowest phone LuneOS runs on when measured in grid units) every
 * number in the log was cut after eight digits: "+31 6 2148...". The list
 * box sat 3 gu in from each side of the page, and with the photo, the count,
 * the call type and the disclosure button taken out, the row had about
 * under 11 gu left for its text.
 *
 * This is checked in grid units, not by asking whether the Text elided. The
 * test host draws with whatever font Qt picks, not Prelude, so a
 * truncation check here can pass with the bug still present. What carries
 * over to the device is the width the row hands its text. Everything in
 * the row is sized in gu, and so is a string's width: Prelude Medium at
 * "medium" measures "+44 20 7946 0958" at 155 px at GridUnit 11, 196 px at
 * 14 and 228 px at 16, about 14.1 to 14.3 gu at all three. A row that gives
 * its text less than numberWidth below elides a full international number.
 *
 * The whole HistoryPage is loaded, not just a row, so the page's list
 * margins and the theme's are both counted.
 *
 * The filter had the same trouble on the same phone: All and Missed took
 * 14 gu each and left it about 7.5 gu, less than its padding and
 * magnifier (4.7 gu) and "Filter" (3.9 gu in Prelude) together, so it
 * read "F...". That too is checked in gu, against filterWidth.
 */
Item {
    id: root

    /// Prelude Medium's widest "+44 20 7946 0958" in gu, plus room for an
    /// ellipsis that is not needed.
    readonly property real numberWidth: Units.gu(14.5)

    /// The filter's padding and magnifier, 4.7 gu, and Prelude's "Filter",
    /// 3.9 gu, with room to spare for what is typed.
    readonly property real filterWidth: Units.gu(10)

    /// Prelude's "Missed", 5.7 gu, and the button's own padding.
    readonly property real buttonWidth: Units.gu(7)

    PhoneUiTheme { id: phoneTheme }

    ContactsModel {
        id: testContacts
        countryCode: "NL"
        function personById(id) { return null; }
    }

    CallTransports { id: testTransports }

    Db8Model {
        id: callGroups
        kind: "com.palm.phonecallgroup:1"
        query: ({ orderBy: "timestamp", desc: true })
    }

    Component {
        id: pageComponent
        HistoryPage {
            appTheme: phoneTheme
            contacts: testContacts
            callTransports: testTransports
            historyModel: callGroups
        }
    }

    TestCase {
        name: "HistoryWidth"
        when: windowShown

        function initTestCase() {
            callGroups.put([{
                groupId: "g-a3", callcount: 2, recentcall_type: "incoming",
                timestamp: new Date(2026, 11, 1, 12, 49).getTime(),
                recentcall_address: { addr: "+442079460958", service: "com.palm.telephony" }
            }]);
        }

        function pageOf(widthGu) {
            var page = createTemporaryObject(pageComponent, root,
                                             { width: Units.gu(widthGu), height: Units.gu(60) });
            verify(page !== null, "the page loads");
            return page;
        }

        function textWidthOnPage(widthGu) {
            var page = pageOf(widthGu);
            verify(page !== null, "the page loads");
            var lines = null;
            tryVerify(function() { lines = findChild(page, "textLines"); return lines !== null && lines.width > 0; },
                      2000, "a call log row shows");
            var name = findChild(page, "nameText");
            verify(name.text.indexOf("7946") >= 0, "the row shows the number: " + name.text);
            return lines.width;
        }

        function phones() {
            return [
                // The narrowest: 540 px at GridUnit 14.
                { tag: "a3",        widthGu: 540 / 14 },
                { tag: "gnex",      widthGu: 720 / 18 },
                { tag: "tissot",    widthGu: 1080 / 26 },
                { tag: "mindphone", widthGu: 480 / 11 },
                { tag: "q25",       widthGu: 720 / 16 },
                { tag: "radon",     widthGu: 720 / 15 }
            ];
        }

        function test_number_fits_data() { return phones(); }
        function test_filter_fits_data() { return phones(); }

        // The filter keeps room for its placeholder, the buttons for their
        // captions, and the three stay on the page and off one another.
        function test_filter_fits(data) {
            var page = pageOf(data.widthGu);
            var filter = findChild(page, "historyFilter");
            verify(filter !== null, "the filter exists");
            waitForRendering(page);
            var f = filter.mapToItem(page, 0, 0);
            verify(filter.width >= root.filterWidth,
                   data.tag + ": the filter is " + (filter.width / Units.gu(1)).toFixed(2)
                   + " gu, \"Filter\" needs " + (root.filterWidth / Units.gu(1)).toFixed(2));
            verify(f.x + filter.width <= page.width, data.tag + ": the filter ends on the page");

            var missed = findChild(page, "missedButton");
            verify(missed !== null, "the Missed button exists");
            var m = missed.mapToItem(page, 0, 0);
            verify(missed.width >= root.buttonWidth,
                   data.tag + ": Missed is " + (missed.width / Units.gu(1)).toFixed(2) + " gu");
            verify(m.x + missed.width <= f.x, data.tag + ": Missed ends before the filter");
        }

        function test_number_fits(data) {
            var w = textWidthOnPage(data.widthGu);
            verify(w >= root.numberWidth,
                   data.tag + ": the row leaves its text " + (w / Units.gu(1)).toFixed(2)
                   + " gu, a number needs " + (root.numberWidth / Units.gu(1)).toFixed(2));
        }
    }
}
