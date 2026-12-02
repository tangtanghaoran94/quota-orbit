#!/bin/zsh
set -eu

if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    print -u2 '请先在终端运行 xcode-select --install，安装完成后再打开此文件。'
    exit 1
fi
exec /usr/bin/python3 "${0:A:h}/tools/install.py"
