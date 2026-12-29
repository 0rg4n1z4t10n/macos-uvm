/* SPDX-License-Identifier: Apache-2.0 */
#pragma once
/* Has the file system do now what it does at a new clone's first write. FD is open for writing. */
void uvm_first_write(int fd);
