#pragma once
#import <Foundation/Foundation.h>

/* All of a macOS: downloaded from Apple, made into a disk by Apple's own tools in a VM of recovery, with a test user, and started on its desktop. docs/apple-silicon/full-macos.md. */
bool full_known(NSString *version);
/* The folder of its files, in FIRST, the folder of the first version's. */
NSString *full_folder(NSString *first, NSString *version);
/* Makes what is missing. Each step leaves its result, so that a new try goes on after the last whole one. */
/* What needs no VM: the small parts, the app image opened, and the request for the ticket, not sent. For a check on a Mac without a hypervisor. */
int full_parts(NSString *version, NSString *first);
int full_make(NSString *version, NSString *first);
/* APP is the path of one app, which then opens on the desktop, or nil. */
int full_open(NSString *version, NSString *first, NSString *app);
/* Deletes the version's files, unless a VM uses them. */
int full_delete(NSString *version, NSString *first);
