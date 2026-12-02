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

import "../qml/views"

/**
 * The SIM PIN card says a SIM is permanently blocked once its PUK has no
 * tries left, and only then.
 */
Item {
    id: root
    width: 480
    height: 800

    // The window reads its colours and images from the app's theme.
    PhoneUiTheme { id: phoneTheme }

    Component { id: windowComponent; SimPinWindow { appTheme: phoneTheme } }

    TestCase {
        name: "SimPinRetries"
        when: windowShown

        property var window: null
        property var sim: null

        function init() {
            window = createTemporaryObject(windowComponent, root);
            verify(window !== null);
            sim = findChild(window, "simPinManager");
            verify(sim !== null);
        }

        function test_no_puk_tries_left_is_blocked() {
            sim.pinRetries = { "1": 0, "9": 0 };
            verify(window._statusMessage.indexOf("permanently blocked") >= 0);
        }

        function test_puk_tries_left_is_not_blocked() {
            sim.pinRetries = { "1": 0, "9": 3 };
            compare(window._statusMessage, "");
        }

        function test_no_pin_tries_left_alone_is_not_blocked() {
            sim.pinRetries = { "1": 0 };
            compare(window._statusMessage, "");
        }
    }
}
