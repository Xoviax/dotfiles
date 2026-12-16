pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services

Variants {
    model: Screens.screens

    Scope {
        id: scope

        required property ShellScreen modelData
        readonly property bool isTouchDisplay: modelData.name === "DP-1"

        Loader {
            active: !scope.isTouchDisplay

            sourceComponent: Scope {
                Exclusions {
                    screen: scope.modelData
                    bar: content.bar
                }

                ContentWindow {
                    id: content

                    screen: scope.modelData
                }
            }
        }

        Loader {
            active: scope.isTouchDisplay

            sourceComponent: TouchDisplayWindow {
                screen: scope.modelData
            }
        }
    }
}
