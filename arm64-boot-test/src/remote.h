#pragma once
#import <Foundation/Foundation.h>

/* A way into the test VM for one SSH key, through the user's own Cloudflare tunnel. Only the VM's SSH server can be reached with it, and the VM has no
 * network. Its files are in ~/Library/Application Support/macos-uvm-boot-test. */
int remote_set_up(NSString *name);
int remote_remove(void);
NSString *remote_name(void); /* nil before the set-up */

/* Lets the connections of one VM in, whose vsock folder is DIR, and starts the tunnel. remote_close ends both. */
int remote_open(const char *dir, NSString *key);
/* The same way in, to a port of this Mac. */
int remote_to_port(int port);
/* Experiments on this Mac itself for that key, in the sandbox of lab.c, for so many hours. Opens nothing if one of its limits doesn't hold, except
 * that the kinds of this Mac's numbers in KNOWN may be read, since the user has said so. */
int lab_session(NSString *key, int hours, bool windows, const char *known);
void remote_close(void);
