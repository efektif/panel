import QtQuick
import qs.Ui
import "."

TextField {
    foreground: Theme.fg
    placeholderTextColor: Theme.dim
    verticalPadding: Theme.sp(6)
    Accessible.name: placeholderText
}
