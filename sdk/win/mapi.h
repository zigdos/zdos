/* <mapi.h>: Simple MAPI's records (mail). There's no mail system:
   loading MAPI32 fails, and programs take that as "no mail". */
#pragma once
#pragma GCC system_header
#include "windows.h"
typedef ULONG_PTR LHANDLE, *LPLHANDLE;
typedef ULONG FLAGS;
typedef struct { ULONG ulReserved, flFlags, nPosition; LPSTR lpszPathName, lpszFileName; LPVOID lpFileType; } MapiFileDesc, *lpMapiFileDesc;
typedef struct { ULONG ulReserved, flFlags, nPosition; PWSTR lpszPathName, lpszFileName; PVOID lpFileType; } MapiFileDescW, *lpMapiFileDescW;
typedef struct { ULONG ulReserved, ulRecipClass; LPSTR lpszName, lpszAddress; ULONG ulEIDSize; LPVOID lpEntryID; } MapiRecipDesc, *lpMapiRecipDesc;
typedef struct { ULONG ulReserved, ulRecipClass; PWSTR lpszName, lpszAddress; ULONG ulEIDSize; PVOID lpEntryID; } MapiRecipDescW, *lpMapiRecipDescW;
typedef struct {
    ULONG ulReserved;
    LPSTR lpszSubject, lpszNoteText, lpszMessageType, lpszDateReceived, lpszConversationID;
    ULONG flFlags;
    lpMapiRecipDesc lpOriginator;
    ULONG nRecipCount;
    lpMapiRecipDesc lpRecips;
    ULONG nFileCount;
    lpMapiFileDesc lpFiles;
} MapiMessage, *lpMapiMessage;
typedef struct {
    ULONG ulReserved;
    PWSTR lpszSubject, lpszNoteText, lpszMessageType, lpszDateReceived, lpszConversationID;
    ULONG flFlags;
    lpMapiRecipDescW lpOriginator;
    ULONG nRecipCount;
    lpMapiRecipDescW lpRecips;
    ULONG nFileCount;
    lpMapiFileDescW lpFiles;
} MapiMessageW, *lpMapiMessageW;
#define MAPI_ORIG 0
#define MAPI_TO 1
#define MAPI_CC 2
#define MAPI_BCC 3
#define MAPI_LOGON_UI 0x1
#define MAPI_DIALOG 0x8
#define MAPI_FORCE_UNICODE 0x40000
#define SUCCESS_SUCCESS 0
#define MAPI_E_USER_ABORT 1
#define MAPI_E_FAILURE 2
typedef ULONG(WINAPI *LPMAPISENDMAIL)(LHANDLE, ULONG_PTR, lpMapiMessage, FLAGS, ULONG);
typedef ULONG(WINAPI *LPMAPISENDMAILW)(LHANDLE, ULONG_PTR, lpMapiMessageW, FLAGS, ULONG);
typedef ULONG(WINAPI *LPMAPISENDDOCUMENTS)(ULONG_PTR, LPSTR, LPSTR, LPSTR, ULONG);
