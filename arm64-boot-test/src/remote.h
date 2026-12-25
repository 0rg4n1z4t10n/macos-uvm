#pragma once
#import <Foundation/Foundation.h>

/* A way into the test VM for one SSH key, through the user's own Cloudflare tunnel. Only the VM's SSH server can be reached with it, and the VM has no
 * network. Its files are in ~/Library/Application Support/macos-uvm-boot-test. */
int remote_set_up(NSString *name);
int remote_remove(void);
NSString *remote_name(void); /* nil before the set-up */

/* Lets the connections of one VM in, whose vsock folder is DIR, and starts the tunnel. remote_close ends both. */
int remote_open(const char *dir, NSString *key);
void remote_close(void);
void remote_vm(const char *dir); /* after the VM was started anew */
