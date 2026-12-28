#!/usr/bin/env python3
"""join11f.py FOLDER KERNEL DRIVER...: join11.py for a system whose files lie in a folder, as compat/whole/whole-macos.py unpacks a whole update. Runs in the folder compat/virtualmac1 of the branch that has join.c."""
import os, sys
import kexts, look


class File:
    def __init__(self, v, path):
        self.path = v.root + path

    def read(self, at, n):
        with open(self.path, "rb") as f:
            f.seek(at)
            return f.read(n)


class Folder:
    def __init__(self, root):
        self.root = root

    def find(self, path):
        if not os.path.lexists(self.root + path):
            raise FileNotFoundError(path)
        return path, 0

    def dir(self, path):
        return {n: path + "/" + n for n in os.listdir(self.root + path)}

    def open(self, path):
        with open(self.root + path, "rb") as f:
            return f.read()


class Image:
    read = 0


if __name__ == "__main__":
    kexts.File = File
    look.volume = lambda folder: (None, Image, Folder(folder))
    import join11
