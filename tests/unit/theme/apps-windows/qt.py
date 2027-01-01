"""A window of Qt's usual widgets."""
import sys
import time

from PyQt6.QtCore import QSize, Qt, QTimer
from PyQt6.QtGui import QIcon
from PyQt6.QtWidgets import (
    QApplication, QCheckBox, QComboBox, QDialogButtonBox, QHBoxLayout, QLabel, QLineEdit, QMainWindow, QProgressBar,
    QPushButton, QRadioButton, QSlider, QSpinBox, QTabWidget, QToolButton, QTreeWidget, QTreeWidgetItem, QVBoxLayout, QWidget,
)

app = QApplication(sys.argv)
app.setDesktopFileName("qt")
window = QMainWindow(windowTitle="qt")
for name in ["File", "Edit", "View"]:
    window.menuBar().addMenu(name).addAction("Something")
bar = window.addToolBar("Main")
for icon, name in [("go-previous", "Back"), ("document-open", "Open"), ("edit-copy", "Copy"), ("edit-delete", "Delete")]:
    bar.addAction(QIcon.fromTheme(icon), name)


def row(*widgets):
    line = QHBoxLayout()
    for widget in widgets:
        line.addWidget(widget)
    line.addStretch()
    return line


def icon(name):
    button = QToolButton(icon=QIcon.fromTheme(name), autoRaise=True)
    button.setIconSize(QSize(48, 48))
    return button


page = QWidget()
column = QVBoxLayout(page)
column.addLayout(row(*map(icon, ["folder", "folder-documents", "folder-pictures", "user-home", "text-x-generic", "org.gnome.Nautilus"])))
suggested = QPushButton("Default", default=True)
column.addLayout(row(QPushButton("Button"), suggested, QPushButton("Disabled", enabled=False)))
column.addLayout(row(QCheckBox("Check", checked=True), QCheckBox("Unchecked"), QRadioButton("Radio", checked=True)))
choice = QComboBox()
choice.addItems(["A choice", "Another"])
column.addLayout(row(choice, QSpinBox(value=12), QLabel("<a href='https://example.org'>A link</a>")))
column.addWidget(QLineEdit("Some text"))
column.addWidget(QSlider(Qt.Orientation.Horizontal, value=60))
column.addWidget(QProgressBar(value=40))
tree = QTreeWidget(columnCount=2, alternatingRowColors=True)
tree.setHeaderLabels(["Name", "Size"])
for cells in [["Selected", "12 KB"], ["Another", "3 MB"], ["A third", "1 GB"]]:
    tree.addTopLevelItem(QTreeWidgetItem(cells))
tree.setCurrentItem(tree.topLevelItem(0))
tabs = QTabWidget()
tabs.addTab(tree, "Files")
tabs.addTab(QWidget(), "Other")
column.addWidget(tabs)
column.addWidget(QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel))
window.setCentralWidget(page)
window.show()


def probe():
    image = QIcon.fromTheme("folder").pixmap(48, 48).toImage()
    print(time.time(), QIcon.themeName(), image.pixelColor(24, 30).name(), flush=True)


timer = QTimer(interval=500)
timer.timeout.connect(probe)
timer.start()
app.exec()
