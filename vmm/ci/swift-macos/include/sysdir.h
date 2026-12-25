// Standard folders, written from macOS's manual pages.
#pragma once

typedef enum {
  SYSDIR_DIRECTORY_APPLICATION = 1, SYSDIR_DIRECTORY_LIBRARY = 5, SYSDIR_DIRECTORY_USER = 7, SYSDIR_DIRECTORY_DOCUMENT = 9, SYSDIR_DIRECTORY_DESKTOP = 12, SYSDIR_DIRECTORY_CACHES = 13,
  SYSDIR_DIRECTORY_APPLICATION_SUPPORT = 14, SYSDIR_DIRECTORY_DOWNLOADS = 15, SYSDIR_DIRECTORY_MOVIES = 17, SYSDIR_DIRECTORY_MUSIC = 18, SYSDIR_DIRECTORY_PICTURES = 19, SYSDIR_DIRECTORY_SHARED_PUBLIC = 21,
} sysdir_search_path_directory_t;
typedef enum { SYSDIR_DOMAIN_MASK_USER = 1, SYSDIR_DOMAIN_MASK_LOCAL = 2, SYSDIR_DOMAIN_MASK_NETWORK = 4, SYSDIR_DOMAIN_MASK_SYSTEM = 8, SYSDIR_DOMAIN_MASK_ALL = 0xffff } sysdir_search_path_domain_mask_t;
typedef unsigned int sysdir_search_path_enumeration_state;

sysdir_search_path_enumeration_state sysdir_start_search_path_enumeration(sysdir_search_path_directory_t dir, sysdir_search_path_domain_mask_t domainMask);
sysdir_search_path_enumeration_state sysdir_get_next_search_path_enumeration(sysdir_search_path_enumeration_state state, char *path);
