# 15. A few bytes in the wrong place

30 December 2026, two in the morning. All of 10.15.7 had just installed itself with Apple's own installer and showed its desktop. But Terminal didn't open. macOS keeps a sum for each 4 KB of a program and had found one page of Terminal that didn't match. In the next start it was a page of another program.

The files were innocent: read from the Recovery, Apple's own tool called Terminal "valid on disk". So the page was right on the disk and wrong in memory, once in some ten thousand pages, each time another.

One thing was new in this system. Apple's installer stores its programs compressed. A page from a compressed file isn't brought by the disk; the processor writes it, a few bytes at a time, wherever the unpacking has got to. Such a write often starts on one page and ends on the next. And the memory it goes to isn't cleared first, as it will be written over anyway. It may have been a page table a moment ago, one of the pages in which macOS notes where memory lies, and our engine watches those.

A test that read a file again and again found nothing, and neither did one that unpacked into new memory: macOS clears what it gives to a program, and that hides the fault. Reading our own code with this picture in mind did. Hours earlier I had written a shortcut for writes to page tables that change nothing of importance, so that eight processors needn't wait for one lock. The shortcut asks where a write went and gets the address at which the processor stumbled. For a write across two pages, that is the start of the second page. So the shortcut took the write for one that began there, put all of its bytes there and dropped those for the first page.

A kernel of 200 lines made for this one question, which turns a page into a table and writes across its edge, found it at once: 86 of 4,000 writes wrong, none with a single processor, none after the cure, which is one comparison. Whether that was all of it, a try on the Mac has to show.

What it teaches: a shortcut has to refuse whatever it wasn't made for, and a write in two halves was never thought of. The slow way beside it had a case for just that, with a comment that says how often it happens. And a test that can hit the fault only by luck costs more than a small one built for the suspicion.
