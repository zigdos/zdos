/* <shlobj.h>: the shell's names for things (item ID lists), its
   special folders (C:\PROGRAMS is "Program Files"), the folder
   chooser, and its interfaces: IShellFolder, IContextMenu, ITaskbarList */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "objbase.h"
#include "propkeydef.h"
#include "shellapi.h"
#include "commctrl.h"
#include "commoncontrols.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct _SHITEMID { USHORT cb; BYTE abID[1]; } SHITEMID;
typedef struct _ITEMIDLIST { SHITEMID mkid; } ITEMIDLIST, *LPITEMIDLIST;
typedef const ITEMIDLIST *LPCITEMIDLIST;
typedef ITEMIDLIST *PIDLIST_ABSOLUTE, *PIDLIST_RELATIVE, *PITEMID_CHILD, *PUIDLIST_RELATIVE;
typedef const ITEMIDLIST *PCIDLIST_ABSOLUTE, *PCUIDLIST_RELATIVE, *PCUITEMID_CHILD, *PCUIDLIST_ABSOLUTE;
typedef const ITEMIDLIST **PCUITEMID_CHILD_ARRAY;
typedef struct _STRRET { UINT uType; union { LPWSTR pOleStr; UINT uOffset; char cStr[MAX_PATH]; }; } STRRET, *LPSTRRET;
#define STRRET_WSTR 0x0000
#define STRRET_OFFSET 0x0001
#define STRRET_CSTR 0x0002
typedef DWORD SHGDNF, SHCONTF, SFGAOF;
#define SHGDN_NORMAL 0x0000
#define SHGDN_INFOLDER 0x0001
#define SHGDN_FOREDITING 0x1000
#define SHGDN_FORADDRESSBAR 0x4000
#define SHGDN_FORPARSING 0x8000
#define SHCONTF_FOLDERS 0x0020
#define SHCONTF_NONFOLDERS 0x0040
#define SHCONTF_INCLUDEHIDDEN 0x0080
#define SFGAO_FOLDER 0x20000000L
#define SFGAO_FILESYSTEM 0x40000000L
#define SFGAO_HASSUBFOLDER 0x80000000L
#define SFGAO_LINK 0x00010000L
#define SFGAO_STREAM 0x00400000L
#define SFGAO_SHARE 0x00020000L
#define SFGAO_BROWSABLE 0x08000000L
#define SFGAO_REMOVABLE 0x02000000L
#define SFGAO_COMPRESSED 0x04000000L
#define SFGAO_READONLY 0x00040000L
#define SFGAO_HIDDEN 0x00080000L
#define SFGAO_CANCOPY 0x00000001L
#define SFGAO_CANMOVE 0x00000002L
#define SFGAO_CANLINK 0x00000004L
#define SFGAO_CANRENAME 0x00000010L
#define SFGAO_CANDELETE 0x00000020L
#define SFGAO_HASPROPSHEET 0x00000040L
#define SFGAO_FILESYSANCESTOR 0x10000000L

/* SPECIAL FOLDERS */
#define CSIDL_DESKTOP 0x0000
#define CSIDL_PROGRAMS 0x0002
#define CSIDL_CONTROLS 0x0003
#define CSIDL_PRINTERS 0x0004
#define CSIDL_PERSONAL 0x0005
#define CSIDL_MYDOCUMENTS CSIDL_PERSONAL
#define CSIDL_FAVORITES 0x0006
#define CSIDL_STARTUP 0x0007
#define CSIDL_RECENT 0x0008
#define CSIDL_SENDTO 0x0009
#define CSIDL_BITBUCKET 0x000a
#define CSIDL_STARTMENU 0x000b
#define CSIDL_MYMUSIC 0x000d
#define CSIDL_MYVIDEO 0x000e
#define CSIDL_DESKTOPDIRECTORY 0x0010
#define CSIDL_DRIVES 0x0011
#define CSIDL_NETWORK 0x0012
#define CSIDL_NETHOOD 0x0013
#define CSIDL_FONTS 0x0014
#define CSIDL_TEMPLATES 0x0015
#define CSIDL_COMMON_STARTMENU 0x0016
#define CSIDL_COMMON_PROGRAMS 0x0017
#define CSIDL_COMMON_STARTUP 0x0018
#define CSIDL_COMMON_DESKTOPDIRECTORY 0x0019
#define CSIDL_APPDATA 0x001a
#define CSIDL_PRINTHOOD 0x001b
#define CSIDL_LOCAL_APPDATA 0x001c
#define CSIDL_COMMON_FAVORITES 0x001f
#define CSIDL_INTERNET_CACHE 0x0020
#define CSIDL_COOKIES 0x0021
#define CSIDL_HISTORY 0x0022
#define CSIDL_COMMON_APPDATA 0x0023
#define CSIDL_WINDOWS 0x0024
#define CSIDL_SYSTEM 0x0025
#define CSIDL_PROGRAM_FILES 0x0026
#define CSIDL_MYPICTURES 0x0027
#define CSIDL_PROFILE 0x0028
#define CSIDL_SYSTEMX86 0x0029
#define CSIDL_PROGRAM_FILESX86 0x002a
#define CSIDL_PROGRAM_FILES_COMMON 0x002b
#define CSIDL_PROGRAM_FILES_COMMONX86 0x002c
#define CSIDL_COMMON_TEMPLATES 0x002d
#define CSIDL_COMMON_DOCUMENTS 0x002e
#define CSIDL_ADMINTOOLS 0x0030
#define CSIDL_FLAG_CREATE 0x8000
#define CSIDL_FLAG_DONT_VERIFY 0x4000
#define CSIDL_FLAG_MASK 0xFF00
#define SHGFP_TYPE_CURRENT 0
#define SHGFP_TYPE_DEFAULT 1
static const KNOWNFOLDERID FOLDERID_Favorites __attribute__((unused)) = {0x1777F761, 0x68AD, 0x4D8A, {0x87, 0xBD, 0x30, 0xB7, 0x59, 0xFA, 0x33, 0xDD}};
static const KNOWNFOLDERID FOLDERID_ProgramFiles __attribute__((unused)) = {0x905e63b6, 0xc1bf, 0x494e, {0xb2, 0x9c, 0x65, 0xb7, 0x32, 0xd3, 0xd2, 0x1a}};
static const KNOWNFOLDERID FOLDERID_ProgramFilesX86 __attribute__((unused)) = {0x7c5a40ef, 0xa0fb, 0x4bfc, {0x87, 0x4a, 0xc0, 0xf2, 0xe0, 0xb9, 0xfa, 0x8e}};
static const KNOWNFOLDERID FOLDERID_ProgramFilesCommon __attribute__((unused)) = {0xf7f1ed05, 0x9f6d, 0x47a2, {0xaa, 0xae, 0x29, 0xd3, 0x17, 0xc6, 0xf0, 0x66}};
static const KNOWNFOLDERID FOLDERID_RoamingAppData __attribute__((unused)) = {0x3eb685db, 0x65f9, 0x4cf6, {0xa0, 0x3a, 0xe3, 0xef, 0x65, 0x72, 0x9f, 0x3d}};
static const KNOWNFOLDERID FOLDERID_LocalAppData __attribute__((unused)) = {0xf1b32785, 0x6fba, 0x4fcf, {0x9d, 0x55, 0x7b, 0x8e, 0x7f, 0x15, 0x70, 0x91}};
static const KNOWNFOLDERID FOLDERID_Documents __attribute__((unused)) = {0xfdd39ad0, 0x238f, 0x46af, {0xad, 0xb4, 0x6c, 0x85, 0x48, 0x03, 0x69, 0xc7}};
static const KNOWNFOLDERID FOLDERID_Desktop __attribute__((unused)) = {0xb4bfcc3a, 0xdb2c, 0x424c, {0xb0, 0x29, 0x7f, 0xe9, 0x9a, 0x87, 0xc6, 0x41}};
static const KNOWNFOLDERID FOLDERID_Profile __attribute__((unused)) = {0x5e6c858f, 0x0e22, 0x4760, {0x9a, 0xfe, 0xea, 0x33, 0x17, 0xb6, 0x71, 0x73}};
static const KNOWNFOLDERID FOLDERID_Windows __attribute__((unused)) = {0xf38bf404, 0x1d43, 0x42f2, {0x93, 0x05, 0x67, 0xde, 0x0b, 0x28, 0xfc, 0x23}};
static const KNOWNFOLDERID FOLDERID_System __attribute__((unused)) = {0x1ac14e77, 0x02e7, 0x4e5d, {0xb7, 0x44, 0x2e, 0xb1, 0xae, 0x51, 0x98, 0xb7}};
#define KF_FLAG_DEFAULT 0x00000000
#define KF_FLAG_CREATE 0x00008000
#define KF_FLAG_NO_ALIAS 0x00001000
#define KF_FLAG_DONT_VERIFY 0x00004000
#define KF_FLAG_DONT_UNEXPAND 0x00002000
#define KF_FLAG_INIT 0x00000800
/* recent documents; SHGetDataFromIDList's data (WIN32_FIND_DATA) */
#define SHARD_PIDL 0x00000001L
#define SHARD_PATHA 0x00000002L
#define SHARD_PATHW 0x00000003L
#ifdef UNICODE
#define SHARD_PATH SHARD_PATHW
#else
#define SHARD_PATH SHARD_PATHA
#endif
void WINAPI SHAddToRecentDocs(UINT, LPCVOID);
#define SHGDFIL_FINDDATA 1
#define SHGDFIL_NETRESOURCE 2
#define SHGDFIL_DESCRIPTIONID 3

HRESULT WINAPI SHGetFolderPathW(HWND, int, HANDLE, DWORD, LPWSTR);
HRESULT WINAPI SHGetFolderPathA(HWND, int, HANDLE, DWORD, LPSTR);
BOOL WINAPI SHGetSpecialFolderPathW(HWND, LPWSTR, int, BOOL);
BOOL WINAPI SHGetSpecialFolderPathA(HWND, LPSTR, int, BOOL);
HRESULT WINAPI SHGetSpecialFolderLocation(HWND, int, PIDLIST_ABSOLUTE *);
HRESULT WINAPI SHGetKnownFolderPath(REFKNOWNFOLDERID, DWORD, HANDLE, PWSTR *);
HRESULT WINAPI SHGetFolderPathEx(REFKNOWNFOLDERID, DWORD, PCWSTR, PWSTR, UINT);
HRESULT WINAPI SHGetImageList(int, REFIID, void **);
BOOL WINAPI Shell_GetImageLists(HIMAGELIST *, HIMAGELIST *);
BOOL WINAPI FileIconInit(BOOL);
HRESULT WINAPI SHGetKnownFolderIDList(REFKNOWNFOLDERID, DWORD, HANDLE, PIDLIST_ABSOLUTE *);
BOOL WINAPI SHGetPathFromIDListW(PCIDLIST_ABSOLUTE, LPWSTR);
BOOL WINAPI SHGetPathFromIDListA(PCIDLIST_ABSOLUTE, LPSTR);
BOOL WINAPI SHGetPathFromIDListEx(PCIDLIST_ABSOLUTE, PWSTR, DWORD, int);
void WINAPI ILFree(PIDLIST_RELATIVE);
void WINAPI SHChangeNotify(LONG, UINT, LPCVOID, LPCVOID);
#define SHCNE_RENAMEITEM 0x00000001L
#define SHCNE_CREATE 0x00000002L
#define SHCNE_DELETE 0x00000004L
#define SHCNE_MKDIR 0x00000008L
#define SHCNE_RMDIR 0x00000010L
#define SHCNE_UPDATEDIR 0x00001000L
#define SHCNE_UPDATEITEM 0x00002000L
#define SHCNE_ASSOCCHANGED 0x08000000L
#define SHCNE_ALLEVENTS 0x7FFFFFFFL
#define SHCNF_IDLIST 0x0000
#define SHCNF_PATHA 0x0001
#define SHCNF_PATHW 0x0005
#define SHCNF_FLUSH 0x1000

typedef int(CALLBACK *BFFCALLBACK)(HWND, UINT, LPARAM, LPARAM);
typedef struct _browseinfoW { HWND hwndOwner; PCIDLIST_ABSOLUTE pidlRoot; LPWSTR pszDisplayName; LPCWSTR lpszTitle; UINT ulFlags; BFFCALLBACK lpfn; LPARAM lParam; int iImage; } BROWSEINFOW, *LPBROWSEINFOW;
PIDLIST_ABSOLUTE WINAPI SHBrowseForFolderW(LPBROWSEINFOW);
typedef struct _browseinfoA { HWND hwndOwner; PCIDLIST_ABSOLUTE pidlRoot; LPSTR pszDisplayName; LPCSTR lpszTitle; UINT ulFlags; BFFCALLBACK lpfn; LPARAM lParam; int iImage; } BROWSEINFOA, *LPBROWSEINFOA;
PIDLIST_ABSOLUTE WINAPI SHBrowseForFolderA(LPBROWSEINFOA);
#define BIF_RETURNONLYFSDIRS 0x00000001
#define BIF_DONTGOBELOWDOMAIN 0x00000002
#define BIF_STATUSTEXT 0x00000004
#define BIF_EDITBOX 0x00000010
#define BIF_VALIDATE 0x00000020
#define BIF_NEWDIALOGSTYLE 0x00000040
#define BIF_USENEWUI (BIF_NEWDIALOGSTYLE | BIF_EDITBOX)
#define BIF_BROWSEINCLUDEFILES 0x00004000
#define BFFM_INITIALIZED 1
#define BFFM_SELCHANGED 2
#define BFFM_VALIDATEFAILEDW 4
#define BFFM_SETSTATUSTEXTW (WM_USER + 104)
#define BFFM_ENABLEOK (WM_USER + 101)
#define BFFM_SETSELECTIONW (WM_USER + 103)

/* THE COMMON FILE DIALOGS (IFileDialog: CLSID_FileOpenDialog ...),
   SHELL ITEMS, LINKS, PROPERTY STORES: their types and GUIDs */
typedef struct IBindCtx IBindCtx;
typedef enum _SIGDN {
    SIGDN_NORMALDISPLAY = 0, SIGDN_PARENTRELATIVEPARSING = (int)0x80018001, SIGDN_DESKTOPABSOLUTEPARSING = (int)0x80028000,
    SIGDN_PARENTRELATIVEEDITING = (int)0x80031001, SIGDN_DESKTOPABSOLUTEEDITING = (int)0x8004c000, SIGDN_FILESYSPATH = (int)0x80058000,
    SIGDN_URL = (int)0x80068000, SIGDN_PARENTRELATIVEFORADDRESSBAR = (int)0x8007c001, SIGDN_PARENTRELATIVE = (int)0x80080001
} SIGDN;
typedef DWORD SICHINTF;
#define SICHINT_DISPLAY 0x00000000
#define SICHINT_CANONICAL 0x10000000
#define SICHINT_ALLFIELDS 0x80000000
typedef enum FDAP { FDAP_BOTTOM = 0, FDAP_TOP = 1 } FDAP;
typedef struct _COMDLG_FILTERSPEC { LPCWSTR pszName, pszSpec; } COMDLG_FILTERSPEC;
typedef DWORD FILEOPENDIALOGOPTIONS;
#define FOS_OVERWRITEPROMPT 0x00000002
#define FOS_STRICTFILETYPES 0x00000004
#define FOS_NOCHANGEDIR 0x00000008
#define FOS_PICKFOLDERS 0x00000020
#define FOS_FORCEFILESYSTEM 0x00000040
#define FOS_ALLNONSTORAGEITEMS 0x00000080
#define FOS_NOVALIDATE 0x00000100
#define FOS_ALLOWMULTISELECT 0x00000200
#define FOS_PATHMUSTEXIST 0x00000800
#define FOS_FILEMUSTEXIST 0x00001000
#define FOS_CREATEPROMPT 0x00002000
#define FOS_SHAREAWARE 0x00004000
#define FOS_NOREADONLYRETURN 0x00008000
#define FOS_NOTESTFILECREATE 0x00010000
#define FOS_HIDEMRUPLACES 0x00020000
#define FOS_HIDEPINNEDPLACES 0x00040000
#define FOS_NODEREFERENCELINKS 0x00100000
#define FOS_OKBUTTONNEEDSINTERACTION 0x00200000
#define FOS_DONTADDTORECENT 0x02000000
#define FOS_FORCESHOWHIDDEN 0x10000000
#define FOS_DEFAULTNOMINIMODE 0x20000000
#define FOS_FORCEPREVIEWPANEON 0x40000000
#define FOS_SUPPORTSTREAMABLEITEMS 0x80000000
#define SLR_NO_UI 0x0001
#define SLR_ANY_MATCH 0x0002
#define SLR_UPDATE 0x0004
#define SLR_NOUPDATE 0x0008
#define SLR_NOSEARCH 0x0010
#define SLR_NOTRACK 0x0020
#define SLGP_SHORTPATH 0x0001
#define SLGP_UNCPRIORITY 0x0002
#define SLGP_RAWPATH 0x0004
#define GIL_FORSHELL 0x0002
static const CLSID CLSID_FileOpenDialog __attribute__((unused)) = {0xDC1C5A9C, 0xE88A, 0x4dde, {0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7}};
static const CLSID CLSID_FileSaveDialog __attribute__((unused)) = {0xC0B4E2F3, 0xBA21, 0x4773, {0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B}};
static const IID IID_IModalWindow __attribute__((unused)) = {0xb4db1657, 0x70d7, 0x485e, {0x8e, 0x3e, 0x6f, 0xcb, 0x5a, 0x5c, 0x18, 0x02}};
static const IID IID_IFileDialog __attribute__((unused)) = {0x42f85136, 0xdb7e, 0x439c, {0x85, 0xf1, 0xe4, 0x07, 0x5d, 0x13, 0x5f, 0xc8}};
static const IID IID_IFileOpenDialog __attribute__((unused)) = {0xd57c7288, 0xd4ad, 0x4768, {0xbe, 0x02, 0x9d, 0x96, 0x95, 0x32, 0xd9, 0x60}};
static const IID IID_IFileSaveDialog __attribute__((unused)) = {0x84bccd23, 0x5fde, 0x4cdb, {0xae, 0xa4, 0xaf, 0x64, 0xb8, 0x3d, 0x78, 0xab}};
static const IID IID_IShellItem __attribute__((unused)) = {0x43826d1e, 0xe718, 0x42ee, {0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe}};
static const IID IID_IFileDialogEvents __attribute__((unused)) = {0x973510db, 0x7d7f, 0x452b, {0x89, 0x75, 0x74, 0xa8, 0x58, 0x28, 0xd3, 0x54}};
static const IID IID_IFileDialogCustomize __attribute__((unused)) = {0xe6fdd21a, 0x163f, 0x4975, {0x9c, 0x8c, 0xa6, 0x9f, 0x1b, 0xa3, 0x70, 0x34}};
static const IID IID_IFileDialogControlEvents __attribute__((unused)) = {0x36116642, 0xd713, 0x4b97, {0x9b, 0x83, 0x74, 0x84, 0xa9, 0xd0, 0x04, 0x33}};
static const IID IID_IOleWindow __attribute__((unused)) = {0x00000114, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IShellItemArray __attribute__((unused)) = {0xb63ea76d, 0x1f85, 0x456f, {0xa1, 0x9c, 0x48, 0x15, 0x9e, 0xfa, 0x85, 0x8b}};
static const CLSID CLSID_ShellLink __attribute__((unused)) = {0x00021401, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IShellLinkW __attribute__((unused)) = {0x000214F9, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IShellIcon __attribute__((unused)) = {0x000214E5, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IPropertyStore __attribute__((unused)) = {0x886d8eeb, 0x8cf2, 0x4446, {0x8d, 0x02, 0xcd, 0xba, 0x1d, 0xbd, 0xcf, 0x99}};
#define IID_IShellLink IID_IShellLinkW
#define IShellLink IShellLinkW
HRESULT WINAPI SHCreateItemFromParsingName(PCWSTR, IBindCtx *, REFIID, void **);
HRESULT WINAPI SHCreateItemFromIDList(PCIDLIST_ABSOLUTE, REFIID, void **);
HRESULT WINAPI SHGetIDListFromObject(IUnknown *, PIDLIST_ABSOLUTE *);
HRESULT WINAPI SHParseDisplayName(PCWSTR, IBindCtx *, PIDLIST_ABSOLUTE *, SFGAOF, SFGAOF *);
HRESULT WINAPI SHOpenFolderAndSelectItems(PCIDLIST_ABSOLUTE, UINT, PCUITEMID_CHILD_ARRAY, DWORD);
#define OFASI_EDIT 0x0001
#define OFASI_OPENDESKTOP 0x0002
int WINAPI SHCreateDirectoryExW(HWND, LPCWSTR, const SECURITY_ATTRIBUTES *);
int WINAPI SHCreateDirectory(HWND, PCWSTR);
HRESULT WINAPI SHGetPropertyStoreForWindow(HWND, REFIID, void **);
HRESULT WINAPI SetCurrentProcessExplicitAppUserModelID(PCWSTR);
HRESULT WINAPI GetCurrentProcessExplicitAppUserModelID(PWSTR *);
#define SHCreateDirectoryEx SHCreateDirectoryExW

/* INTERFACES (C++); their MIDL guards, as Windows' headers have them */
#define __IShellFolder_INTERFACE_DEFINED__
#define __IEnumIDList_INTERFACE_DEFINED__
#define __IShellItem_INTERFACE_DEFINED__
#define __IShellItemArray_INTERFACE_DEFINED__
#define __IEnumExplorerCommand_INTERFACE_DEFINED__
#define __IExplorerCommand_INTERFACE_DEFINED__
#define __IContextMenu_INTERFACE_DEFINED__
#define __IContextMenu2_INTERFACE_DEFINED__
#define __IContextMenu3_INTERFACE_DEFINED__
#define __IShellExtInit_INTERFACE_DEFINED__
#define __ITaskbarList_INTERFACE_DEFINED__
#define __ITaskbarList2_INTERFACE_DEFINED__
#define __ITaskbarList3_INTERFACE_DEFINED__
static const IID IID_IShellFolder __attribute__((unused)) = {0x000214E6, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IEnumIDList __attribute__((unused)) = {0x000214F2, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IContextMenu __attribute__((unused)) = {0x000214e4, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IContextMenu2 __attribute__((unused)) = {0x000214f4, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_IContextMenu3 __attribute__((unused)) = {0xbcfce0a0, 0xec17, 0x11d0, {0x8d, 0x10, 0x00, 0xa0, 0xc9, 0x0f, 0x27, 0x19}};
static const IID IID_IShellExtInit __attribute__((unused)) = {0x000214E8, 0, 0, {0xC0, 0, 0, 0, 0, 0, 0, 0x46}};
static const IID IID_ITaskbarList __attribute__((unused)) = {0x56FDF342, 0xFD6D, 0x11d0, {0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90}};
static const IID IID_ITaskbarList2 __attribute__((unused)) = {0x602D4995, 0xB13A, 0x429b, {0xA6, 0x6E, 0x19, 0x35, 0xE4, 0x4F, 0x43, 0x17}};
static const IID IID_ITaskbarList3 __attribute__((unused)) = {0xea1afb91, 0x9e28, 0x4b86, {0x90, 0xe9, 0x9e, 0x9f, 0x8a, 0x5e, 0xef, 0xaf}};
static const CLSID CLSID_TaskbarList __attribute__((unused)) = {0x56FDF344, 0xFD6D, 0x11d0, {0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90}};
typedef struct _CMINVOKECOMMANDINFO { DWORD cbSize, fMask; HWND hwnd; LPCSTR lpVerb, lpParameters, lpDirectory; int nShow; DWORD dwHotKey; HANDLE hIcon; } CMINVOKECOMMANDINFO, *LPCMINVOKECOMMANDINFO;
typedef struct _CMInvokeCommandInfoEx {
    DWORD cbSize, fMask;
    HWND hwnd;
    LPCSTR lpVerb, lpParameters, lpDirectory;
    int nShow;
    DWORD dwHotKey;
    HANDLE hIcon;
    LPCSTR lpTitle;
    LPCWSTR lpVerbW, lpParametersW, lpDirectoryW, lpTitleW;
    POINT ptInvoke;
} CMINVOKECOMMANDINFOEX, *LPCMINVOKECOMMANDINFOEX;
#define CMF_NORMAL 0x00000000
#define CMF_DEFAULTONLY 0x00000001
#define CMF_VERBSONLY 0x00000002
#define CMF_EXPLORE 0x00000004
#define CMF_NOVERBS 0x00000008
#define CMF_CANRENAME 0x00000010
#define CMF_EXTENDEDVERBS 0x00000100
#define CMIC_MASK_HOTKEY 0x00000020
#define CMIC_MASK_ICON 0x00000010
#define CMIC_MASK_FLAG_NO_UI 0x00000400
#define CMIC_MASK_UNICODE 0x00004000
#define CMIC_MASK_NO_CONSOLE 0x00008000
#define CMIC_MASK_PTINVOKE 0x20000000
#define GCS_VERBA 0x00000000
#define GCS_HELPTEXTA 0x00000001
#define GCS_VALIDATEA 0x00000002
#define GCS_UNICODE 0x00000004
#define GCS_VERBW 0x00000004
#define GCS_HELPTEXTW 0x00000005
#define GCS_VALIDATEW 0x00000006
#define GCS_HELPTEXT GCS_HELPTEXTW
#define GCS_VERB GCS_VERBW
typedef enum TBPFLAG { TBPF_NOPROGRESS = 0, TBPF_INDETERMINATE = 1, TBPF_NORMAL = 2, TBPF_ERROR = 4, TBPF_PAUSED = 8 } TBPFLAG;
struct _IMAGELIST;
typedef enum THUMBBUTTONMASK { THB_BITMAP = 0x1, THB_ICON = 0x2, THB_TOOLTIP = 0x4, THB_FLAGS = 0x8 } THUMBBUTTONMASK;
typedef enum THUMBBUTTONFLAGS {
    THBF_ENABLED = 0,
    THBF_DISABLED = 0x1,
    THBF_DISMISSONCLICK = 0x2,
    THBF_NOBACKGROUND = 0x4,
    THBF_HIDDEN = 0x8,
    THBF_NONINTERACTIVE = 0x10
} THUMBBUTTONFLAGS;
typedef struct THUMBBUTTON {
    THUMBBUTTONMASK dwMask;
    UINT iId, iBitmap;
    HICON hIcon;
    WCHAR szTip[260];
    THUMBBUTTONFLAGS dwFlags;
} THUMBBUTTON, *LPTHUMBBUTTON;
/* the interfaces: C (lpVtbl, base methods repeated) and C++ */
typedef struct IBindCtx IBindCtx;
typedef struct IContextMenu IContextMenu;
typedef struct IContextMenu2 IContextMenu2;
typedef struct IContextMenu3 IContextMenu3;
typedef struct IEnumIDList IEnumIDList;
typedef struct IEnumShellItems IEnumShellItems;
typedef struct IFileDialog IFileDialog;
typedef struct IFileDialogEvents IFileDialogEvents;
typedef struct IFileDialogCustomize IFileDialogCustomize;
typedef struct IFileDialogControlEvents IFileDialogControlEvents;
typedef struct IOleWindow IOleWindow;
typedef struct IFileOpenDialog IFileOpenDialog;
typedef struct IFileOperationProgressSink IFileOperationProgressSink;
typedef struct IFileSaveDialog IFileSaveDialog;
typedef struct IModalWindow IModalWindow;
typedef struct IPropertyDescriptionList IPropertyDescriptionList;
typedef struct IPropertyStore IPropertyStore;
typedef struct IShellExtInit IShellExtInit;
typedef struct IShellFolder IShellFolder;
typedef struct IShellIcon IShellIcon;
typedef struct IShellItem IShellItem;
typedef struct IShellItemArray IShellItemArray;
typedef struct IShellItemFilter IShellItemFilter;
typedef struct IShellLinkW IShellLinkW;
typedef struct ITaskbarList ITaskbarList;
typedef struct ITaskbarList2 ITaskbarList2;
typedef struct ITaskbarList3 ITaskbarList3;
#undef INTERFACE
#define INTERFACE IEnumIDList
DECLARE_INTERFACE_(IEnumIDList, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Next)(THIS_ ULONG celt, PITEMID_CHILD *rgelt, ULONG *fetched) PURE;
    STDMETHOD(Skip)(THIS_ ULONG celt) PURE;
    STDMETHOD(Reset)(THIS) PURE;
    STDMETHOD(Clone)(THIS_ IEnumIDList **out) PURE;
};
#undef INTERFACE
#define INTERFACE IShellFolder
DECLARE_INTERFACE_(IShellFolder, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(ParseDisplayName)(THIS_ HWND hwnd, IBindCtx *bc, LPWSTR name, ULONG *eaten, PIDLIST_RELATIVE *pidl, ULONG *attrs) PURE;
    STDMETHOD(EnumObjects)(THIS_ HWND hwnd, SHCONTF flags, IEnumIDList **out) PURE;
    STDMETHOD(BindToObject)(THIS_ PCUIDLIST_RELATIVE pidl, IBindCtx *bc, REFIID riid, void **out) PURE;
    STDMETHOD(BindToStorage)(THIS_ PCUIDLIST_RELATIVE pidl, IBindCtx *bc, REFIID riid, void **out) PURE;
    STDMETHOD(CompareIDs)(THIS_ LPARAM l, PCUIDLIST_RELATIVE a, PCUIDLIST_RELATIVE b) PURE;
    STDMETHOD(CreateViewObject)(THIS_ HWND hwnd, REFIID riid, void **out) PURE;
    STDMETHOD(GetAttributesOf)(THIS_ UINT n, PCUITEMID_CHILD_ARRAY items, SFGAOF *out) PURE;
    STDMETHOD(GetUIObjectOf)(THIS_ HWND hwnd, UINT n, PCUITEMID_CHILD_ARRAY items, REFIID riid, UINT *reserved, void **out) PURE;
    STDMETHOD(GetDisplayNameOf)(THIS_ PCUITEMID_CHILD pidl, SHGDNF flags, STRRET *out) PURE;
    STDMETHOD(SetNameOf)(THIS_ HWND hwnd, PCUITEMID_CHILD pidl, LPCWSTR name, SHGDNF flags, PITEMID_CHILD *out) PURE;
};
#undef INTERFACE
#define INTERFACE IContextMenu
DECLARE_INTERFACE_(IContextMenu, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(QueryContextMenu)(THIS_ HMENU menu, UINT index, UINT first, UINT last, UINT flags) PURE;
    STDMETHOD(InvokeCommand)(THIS_ CMINVOKECOMMANDINFO *info) PURE;
    STDMETHOD(GetCommandString)(THIS_ UINT_PTR cmd, UINT type, UINT *reserved, CHAR *name, UINT max) PURE;
};
#undef INTERFACE
#define INTERFACE IContextMenu2
DECLARE_INTERFACE_(IContextMenu2, IContextMenu) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(QueryContextMenu)(THIS_ HMENU menu, UINT index, UINT first, UINT last, UINT flags) PURE;
    STDMETHOD(InvokeCommand)(THIS_ CMINVOKECOMMANDINFO *info) PURE;
    STDMETHOD(GetCommandString)(THIS_ UINT_PTR cmd, UINT type, UINT *reserved, CHAR *name, UINT max) PURE;
#endif
    STDMETHOD(HandleMenuMsg)(THIS_ UINT msg, WPARAM wp, LPARAM lp) PURE;
};
#undef INTERFACE
#define INTERFACE IContextMenu3
DECLARE_INTERFACE_(IContextMenu3, IContextMenu2) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(QueryContextMenu)(THIS_ HMENU menu, UINT index, UINT first, UINT last, UINT flags) PURE;
    STDMETHOD(InvokeCommand)(THIS_ CMINVOKECOMMANDINFO *info) PURE;
    STDMETHOD(GetCommandString)(THIS_ UINT_PTR cmd, UINT type, UINT *reserved, CHAR *name, UINT max) PURE;
    STDMETHOD(HandleMenuMsg)(THIS_ UINT msg, WPARAM wp, LPARAM lp) PURE;
#endif
    STDMETHOD(HandleMenuMsg2)(THIS_ UINT msg, WPARAM wp, LPARAM lp, LRESULT *result) PURE;
};
#undef INTERFACE
#define INTERFACE IShellExtInit
DECLARE_INTERFACE_(IShellExtInit, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Initialize)(THIS_ PCIDLIST_ABSOLUTE folder, IDataObject *data, HKEY key) PURE;
};
#undef INTERFACE
#define INTERFACE ITaskbarList
DECLARE_INTERFACE_(ITaskbarList, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(HrInit)(THIS) PURE;
    STDMETHOD(AddTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(DeleteTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(ActivateTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(SetActiveAlt)(THIS_ HWND hwnd) PURE;
};
#undef INTERFACE
#define INTERFACE ITaskbarList2
DECLARE_INTERFACE_(ITaskbarList2, ITaskbarList) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(HrInit)(THIS) PURE;
    STDMETHOD(AddTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(DeleteTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(ActivateTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(SetActiveAlt)(THIS_ HWND hwnd) PURE;
#endif
    STDMETHOD(MarkFullscreenWindow)(THIS_ HWND hwnd, BOOL full) PURE;
};
#undef INTERFACE
#define INTERFACE ITaskbarList3
DECLARE_INTERFACE_(ITaskbarList3, ITaskbarList2) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(HrInit)(THIS) PURE;
    STDMETHOD(AddTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(DeleteTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(ActivateTab)(THIS_ HWND hwnd) PURE;
    STDMETHOD(SetActiveAlt)(THIS_ HWND hwnd) PURE;
    STDMETHOD(MarkFullscreenWindow)(THIS_ HWND hwnd, BOOL full) PURE;
#endif
    STDMETHOD(SetProgressValue)(THIS_ HWND hwnd, ULONGLONG done, ULONGLONG total) PURE;
    STDMETHOD(SetProgressState)(THIS_ HWND hwnd, TBPFLAG flags) PURE;
    STDMETHOD(RegisterTab)(THIS_ HWND tab, HWND mdi) PURE;
    STDMETHOD(UnregisterTab)(THIS_ HWND tab) PURE;
    STDMETHOD(SetTabOrder)(THIS_ HWND tab, HWND before) PURE;
    STDMETHOD(SetTabActive)(THIS_ HWND tab, HWND mdi, DWORD reserved) PURE;
    STDMETHOD(ThumbBarAddButtons)(THIS_ HWND hwnd, UINT n, LPTHUMBBUTTON buttons) PURE;
    STDMETHOD(ThumbBarUpdateButtons)(THIS_ HWND hwnd, UINT n, LPTHUMBBUTTON buttons) PURE;
    STDMETHOD(ThumbBarSetImageList)(THIS_ HWND hwnd, struct _IMAGELIST *list) PURE;
    STDMETHOD(SetOverlayIcon)(THIS_ HWND hwnd, HICON icon, LPCWSTR text) PURE;
    STDMETHOD(SetThumbnailTooltip)(THIS_ HWND hwnd, LPCWSTR tip) PURE;
    STDMETHOD(SetThumbnailClip)(THIS_ HWND hwnd, RECT *clip) PURE;
};
#undef INTERFACE
#define INTERFACE IShellIcon
DECLARE_INTERFACE_(IShellIcon, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetIconOf)(THIS_ PCUITEMID_CHILD pidl, UINT flags, int *index) PURE;
};
#undef INTERFACE
#define INTERFACE IShellLinkW
DECLARE_INTERFACE_(IShellLinkW, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetPath)(THIS_ LPWSTR file, int cch, WIN32_FIND_DATAW *fd, DWORD flags) PURE;
    STDMETHOD(GetIDList)(THIS_ PIDLIST_ABSOLUTE *pidl) PURE;
    STDMETHOD(SetIDList)(THIS_ PCIDLIST_ABSOLUTE pidl) PURE;
    STDMETHOD(GetDescription)(THIS_ LPWSTR name, int cch) PURE;
    STDMETHOD(SetDescription)(THIS_ LPCWSTR name) PURE;
    STDMETHOD(GetWorkingDirectory)(THIS_ LPWSTR dir, int cch) PURE;
    STDMETHOD(SetWorkingDirectory)(THIS_ LPCWSTR dir) PURE;
    STDMETHOD(GetArguments)(THIS_ LPWSTR args, int cch) PURE;
    STDMETHOD(SetArguments)(THIS_ LPCWSTR args) PURE;
    STDMETHOD(GetHotkey)(THIS_ WORD *key) PURE;
    STDMETHOD(SetHotkey)(THIS_ WORD key) PURE;
    STDMETHOD(GetShowCmd)(THIS_ int *show) PURE;
    STDMETHOD(SetShowCmd)(THIS_ int show) PURE;
    STDMETHOD(GetIconLocation)(THIS_ LPWSTR path, int cch, int *index) PURE;
    STDMETHOD(SetIconLocation)(THIS_ LPCWSTR path, int index) PURE;
    STDMETHOD(SetRelativePath)(THIS_ LPCWSTR path, DWORD reserved) PURE;
    STDMETHOD(Resolve)(THIS_ HWND hwnd, DWORD flags) PURE;
    STDMETHOD(SetPath)(THIS_ LPCWSTR file) PURE;
};
#undef INTERFACE
#define INTERFACE IShellItem
DECLARE_INTERFACE_(IShellItem, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(BindToHandler)(THIS_ IBindCtx *bc, REFGUID bhid, REFIID riid, void **out) PURE;
    STDMETHOD(GetParent)(THIS_ IShellItem **out) PURE;
    STDMETHOD(GetDisplayName)(THIS_ SIGDN kind, LPWSTR *name) PURE;
    STDMETHOD(GetAttributes)(THIS_ SFGAOF mask, SFGAOF *attrs) PURE;
    STDMETHOD(Compare)(THIS_ IShellItem *other, SICHINTF hint, int *order) PURE;
};
#undef INTERFACE
#define INTERFACE IShellItemArray
DECLARE_INTERFACE_(IShellItemArray, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(BindToHandler)(THIS_ IBindCtx *bc, REFGUID bhid, REFIID riid, void **out) PURE;
    STDMETHOD(GetPropertyStore)(THIS_ DWORD flags, REFIID riid, void **out) PURE;
    STDMETHOD(GetPropertyDescriptionList)(THIS_ REFPROPERTYKEY key, REFIID riid, void **out) PURE;
    STDMETHOD(GetAttributes)(THIS_ DWORD how, SFGAOF mask, SFGAOF *attrs) PURE;
    STDMETHOD(GetCount)(THIS_ DWORD *count) PURE;
    STDMETHOD(GetItemAt)(THIS_ DWORD index, IShellItem **out) PURE;
    STDMETHOD(EnumItems)(THIS_ IEnumShellItems **out) PURE;
};
/* Explorer commands (a shell extension's verbs) */
enum { ECS_ENABLED = 0, ECS_DISABLED = 0x1, ECS_HIDDEN = 0x2, ECS_CHECKBOX = 0x4, ECS_CHECKED = 0x8, ECS_RADIOCHECK = 0x10 };
typedef DWORD EXPCMDSTATE;
enum {
    ECF_DEFAULT = 0, ECF_HASSUBCOMMANDS = 0x1, ECF_HASSPLITBUTTON = 0x2, ECF_HIDELABEL = 0x4, ECF_ISSEPARATOR = 0x8,
    ECF_HASLUASHIELD = 0x10, ECF_SEPARATORBEFORE = 0x20, ECF_SEPARATORAFTER = 0x40, ECF_ISDROPDOWN = 0x80,
    ECF_TOGGLEABLE = 0x100, ECF_AUTOMENUICONS = 0x200
};
typedef DWORD EXPCMDFLAGS;
typedef struct IExplorerCommand IExplorerCommand;
typedef struct IEnumExplorerCommand IEnumExplorerCommand;
static const IID IID_IExplorerCommand __attribute__((unused)) = {0xa08ce4d0, 0xfa25, 0x44ab, {0xb5, 0x7c, 0xc7, 0xb1, 0xc3, 0x23, 0xe0, 0xb9}};
static const IID IID_IEnumExplorerCommand __attribute__((unused)) = {0xa88826f8, 0x186f, 0x4987, {0xaa, 0xde, 0xea, 0x0c, 0xef, 0x8f, 0xbf, 0xe8}};
#undef INTERFACE
#define INTERFACE IEnumExplorerCommand
DECLARE_INTERFACE_(IEnumExplorerCommand, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Next)(THIS_ ULONG count, IExplorerCommand **out, ULONG *fetched) PURE;
    STDMETHOD(Skip)(THIS_ ULONG count) PURE;
    STDMETHOD(Reset)(THIS) PURE;
    STDMETHOD(Clone)(THIS_ IEnumExplorerCommand **out) PURE;
};
#undef INTERFACE
#define INTERFACE IExplorerCommand
DECLARE_INTERFACE_(IExplorerCommand, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetTitle)(THIS_ IShellItemArray *items, LPWSTR *name) PURE;
    STDMETHOD(GetIcon)(THIS_ IShellItemArray *items, LPWSTR *icon) PURE;
    STDMETHOD(GetToolTip)(THIS_ IShellItemArray *items, LPWSTR *tip) PURE;
    STDMETHOD(GetCanonicalName)(THIS_ GUID *name) PURE;
    STDMETHOD(GetState)(THIS_ IShellItemArray *items, BOOL slow_ok, EXPCMDSTATE *state) PURE;
    STDMETHOD(Invoke)(THIS_ IShellItemArray *items, IBindCtx *bc) PURE;
    STDMETHOD(GetFlags)(THIS_ EXPCMDFLAGS *flags) PURE;
    STDMETHOD(EnumSubCommands)(THIS_ IEnumExplorerCommand **out) PURE;
};
#undef INTERFACE
#define INTERFACE IModalWindow
DECLARE_INTERFACE_(IModalWindow, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(Show)(THIS_ HWND owner) PURE;
};
#undef INTERFACE
#define INTERFACE IFileDialog
DECLARE_INTERFACE_(IFileDialog, IModalWindow) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(Show)(THIS_ HWND owner) PURE;
#endif
    STDMETHOD(SetFileTypes)(THIS_ UINT count, const COMDLG_FILTERSPEC *specs) PURE;
    STDMETHOD(SetFileTypeIndex)(THIS_ UINT index) PURE;
    STDMETHOD(GetFileTypeIndex)(THIS_ UINT *index) PURE;
    STDMETHOD(Advise)(THIS_ IFileDialogEvents *events, DWORD *cookie) PURE;
    STDMETHOD(Unadvise)(THIS_ DWORD cookie) PURE;
    STDMETHOD(SetOptions)(THIS_ FILEOPENDIALOGOPTIONS options) PURE;
    STDMETHOD(GetOptions)(THIS_ FILEOPENDIALOGOPTIONS *options) PURE;
    STDMETHOD(SetDefaultFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(SetFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(GetFolder)(THIS_ IShellItem **out) PURE;
    STDMETHOD(GetCurrentSelection)(THIS_ IShellItem **out) PURE;
    STDMETHOD(SetFileName)(THIS_ LPCWSTR name) PURE;
    STDMETHOD(GetFileName)(THIS_ LPWSTR *name) PURE;
    STDMETHOD(SetTitle)(THIS_ LPCWSTR title) PURE;
    STDMETHOD(SetOkButtonLabel)(THIS_ LPCWSTR text) PURE;
    STDMETHOD(SetFileNameLabel)(THIS_ LPCWSTR label) PURE;
    STDMETHOD(GetResult)(THIS_ IShellItem **out) PURE;
    STDMETHOD(AddPlace)(THIS_ IShellItem *item, FDAP where) PURE;
    STDMETHOD(SetDefaultExtension)(THIS_ LPCWSTR ext) PURE;
    STDMETHOD(Close)(THIS_ HRESULT hr) PURE;
    STDMETHOD(SetClientGuid)(THIS_ REFGUID guid) PURE;
    STDMETHOD(ClearClientData)(THIS) PURE;
    STDMETHOD(SetFilter)(THIS_ IShellItemFilter *filter) PURE;
};
#undef INTERFACE
#define INTERFACE IFileOpenDialog
DECLARE_INTERFACE_(IFileOpenDialog, IFileDialog) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(Show)(THIS_ HWND owner) PURE;
    STDMETHOD(SetFileTypes)(THIS_ UINT count, const COMDLG_FILTERSPEC *specs) PURE;
    STDMETHOD(SetFileTypeIndex)(THIS_ UINT index) PURE;
    STDMETHOD(GetFileTypeIndex)(THIS_ UINT *index) PURE;
    STDMETHOD(Advise)(THIS_ IFileDialogEvents *events, DWORD *cookie) PURE;
    STDMETHOD(Unadvise)(THIS_ DWORD cookie) PURE;
    STDMETHOD(SetOptions)(THIS_ FILEOPENDIALOGOPTIONS options) PURE;
    STDMETHOD(GetOptions)(THIS_ FILEOPENDIALOGOPTIONS *options) PURE;
    STDMETHOD(SetDefaultFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(SetFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(GetFolder)(THIS_ IShellItem **out) PURE;
    STDMETHOD(GetCurrentSelection)(THIS_ IShellItem **out) PURE;
    STDMETHOD(SetFileName)(THIS_ LPCWSTR name) PURE;
    STDMETHOD(GetFileName)(THIS_ LPWSTR *name) PURE;
    STDMETHOD(SetTitle)(THIS_ LPCWSTR title) PURE;
    STDMETHOD(SetOkButtonLabel)(THIS_ LPCWSTR text) PURE;
    STDMETHOD(SetFileNameLabel)(THIS_ LPCWSTR label) PURE;
    STDMETHOD(GetResult)(THIS_ IShellItem **out) PURE;
    STDMETHOD(AddPlace)(THIS_ IShellItem *item, FDAP where) PURE;
    STDMETHOD(SetDefaultExtension)(THIS_ LPCWSTR ext) PURE;
    STDMETHOD(Close)(THIS_ HRESULT hr) PURE;
    STDMETHOD(SetClientGuid)(THIS_ REFGUID guid) PURE;
    STDMETHOD(ClearClientData)(THIS) PURE;
    STDMETHOD(SetFilter)(THIS_ IShellItemFilter *filter) PURE;
#endif
    STDMETHOD(GetResults)(THIS_ IShellItemArray **out) PURE;
    STDMETHOD(GetSelectedItems)(THIS_ IShellItemArray **out) PURE;
};
#undef INTERFACE
#define INTERFACE IFileSaveDialog
DECLARE_INTERFACE_(IFileSaveDialog, IFileDialog) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
    STDMETHOD(Show)(THIS_ HWND owner) PURE;
    STDMETHOD(SetFileTypes)(THIS_ UINT count, const COMDLG_FILTERSPEC *specs) PURE;
    STDMETHOD(SetFileTypeIndex)(THIS_ UINT index) PURE;
    STDMETHOD(GetFileTypeIndex)(THIS_ UINT *index) PURE;
    STDMETHOD(Advise)(THIS_ IFileDialogEvents *events, DWORD *cookie) PURE;
    STDMETHOD(Unadvise)(THIS_ DWORD cookie) PURE;
    STDMETHOD(SetOptions)(THIS_ FILEOPENDIALOGOPTIONS options) PURE;
    STDMETHOD(GetOptions)(THIS_ FILEOPENDIALOGOPTIONS *options) PURE;
    STDMETHOD(SetDefaultFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(SetFolder)(THIS_ IShellItem *item) PURE;
    STDMETHOD(GetFolder)(THIS_ IShellItem **out) PURE;
    STDMETHOD(GetCurrentSelection)(THIS_ IShellItem **out) PURE;
    STDMETHOD(SetFileName)(THIS_ LPCWSTR name) PURE;
    STDMETHOD(GetFileName)(THIS_ LPWSTR *name) PURE;
    STDMETHOD(SetTitle)(THIS_ LPCWSTR title) PURE;
    STDMETHOD(SetOkButtonLabel)(THIS_ LPCWSTR text) PURE;
    STDMETHOD(SetFileNameLabel)(THIS_ LPCWSTR label) PURE;
    STDMETHOD(GetResult)(THIS_ IShellItem **out) PURE;
    STDMETHOD(AddPlace)(THIS_ IShellItem *item, FDAP where) PURE;
    STDMETHOD(SetDefaultExtension)(THIS_ LPCWSTR ext) PURE;
    STDMETHOD(Close)(THIS_ HRESULT hr) PURE;
    STDMETHOD(SetClientGuid)(THIS_ REFGUID guid) PURE;
    STDMETHOD(ClearClientData)(THIS) PURE;
    STDMETHOD(SetFilter)(THIS_ IShellItemFilter *filter) PURE;
#endif
    STDMETHOD(SetSaveAsItem)(THIS_ IShellItem *item) PURE;
    STDMETHOD(SetProperties)(THIS_ IPropertyStore *store) PURE;
    STDMETHOD(SetCollectedProperties)(THIS_ IPropertyDescriptionList *list, BOOL append) PURE;
    STDMETHOD(GetProperties)(THIS_ IPropertyStore **out) PURE;
    STDMETHOD(ApplyProperties)(THIS_ IShellItem *item, IPropertyStore *store, HWND hwnd, IFileOperationProgressSink *sink) PURE;
};
#undef INTERFACE
#define INTERFACE IFileDialogEvents
typedef enum FDE_SHAREVIOLATION_RESPONSE { FDESVR_DEFAULT, FDESVR_ACCEPT, FDESVR_REFUSE } FDE_SHAREVIOLATION_RESPONSE;
typedef enum FDE_OVERWRITE_RESPONSE { FDEOR_DEFAULT, FDEOR_ACCEPT, FDEOR_REFUSE } FDE_OVERWRITE_RESPONSE;
DECLARE_INTERFACE_(IFileDialogEvents, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(OnFileOk)(THIS_ IFileDialog *dialog) PURE;
    STDMETHOD(OnFolderChanging)(THIS_ IFileDialog *dialog, IShellItem *folder) PURE;
    STDMETHOD(OnFolderChange)(THIS_ IFileDialog *dialog) PURE;
    STDMETHOD(OnSelectionChange)(THIS_ IFileDialog *dialog) PURE;
    STDMETHOD(OnShareViolation)(THIS_ IFileDialog *dialog, IShellItem *item, FDE_SHAREVIOLATION_RESPONSE *response) PURE;
    STDMETHOD(OnTypeChange)(THIS_ IFileDialog *dialog) PURE;
    STDMETHOD(OnOverwrite)(THIS_ IFileDialog *dialog, IShellItem *item, FDE_OVERWRITE_RESPONSE *response) PURE;
};
#undef INTERFACE
#define INTERFACE IFileDialogCustomize
typedef enum CDCONTROLSTATEF { CDCS_INACTIVE = 0, CDCS_ENABLED = 1, CDCS_VISIBLE = 2, CDCS_ENABLEDVISIBLE = 3 } CDCONTROLSTATEF;
#ifdef __cplusplus
}
/* flags: combined as flags (Windows' DEFINE_ENUM_FLAG_OPERATORS) */
extern "C++" {
inline CDCONTROLSTATEF operator|(CDCONTROLSTATEF a, CDCONTROLSTATEF b) { return (CDCONTROLSTATEF)((int)a | (int)b); }
inline CDCONTROLSTATEF operator&(CDCONTROLSTATEF a, CDCONTROLSTATEF b) { return (CDCONTROLSTATEF)((int)a & (int)b); }
inline CDCONTROLSTATEF operator~(CDCONTROLSTATEF a) { return (CDCONTROLSTATEF)(~(int)a); }
inline CDCONTROLSTATEF &operator|=(CDCONTROLSTATEF &a, CDCONTROLSTATEF b) { return a = a | b; }
inline CDCONTROLSTATEF &operator&=(CDCONTROLSTATEF &a, CDCONTROLSTATEF b) { return a = a & b; }
}
extern "C" {
#endif
DECLARE_INTERFACE_(IFileDialogCustomize, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(EnableOpenDropDown)(THIS_ DWORD id) PURE;
    STDMETHOD(AddMenu)(THIS_ DWORD id, LPCWSTR label) PURE;
    STDMETHOD(AddPushButton)(THIS_ DWORD id, LPCWSTR label) PURE;
    STDMETHOD(AddComboBox)(THIS_ DWORD id) PURE;
    STDMETHOD(AddRadioButtonList)(THIS_ DWORD id) PURE;
    STDMETHOD(AddCheckButton)(THIS_ DWORD id, LPCWSTR label, BOOL checked) PURE;
    STDMETHOD(AddEditBox)(THIS_ DWORD id, LPCWSTR text) PURE;
    STDMETHOD(AddSeparator)(THIS_ DWORD id) PURE;
    STDMETHOD(AddText)(THIS_ DWORD id, LPCWSTR text) PURE;
    STDMETHOD(SetControlLabel)(THIS_ DWORD id, LPCWSTR label) PURE;
    STDMETHOD(GetControlState)(THIS_ DWORD id, CDCONTROLSTATEF *state) PURE;
    STDMETHOD(SetControlState)(THIS_ DWORD id, CDCONTROLSTATEF state) PURE;
    STDMETHOD(GetEditBoxText)(THIS_ DWORD id, WCHAR **text) PURE;
    STDMETHOD(SetEditBoxText)(THIS_ DWORD id, LPCWSTR text) PURE;
    STDMETHOD(GetCheckButtonState)(THIS_ DWORD id, BOOL *checked) PURE;
    STDMETHOD(SetCheckButtonState)(THIS_ DWORD id, BOOL checked) PURE;
    STDMETHOD(AddControlItem)(THIS_ DWORD id, DWORD item, LPCWSTR label) PURE;
    STDMETHOD(RemoveControlItem)(THIS_ DWORD id, DWORD item) PURE;
    STDMETHOD(RemoveAllControlItems)(THIS_ DWORD id) PURE;
    STDMETHOD(GetControlItemState)(THIS_ DWORD id, DWORD item, CDCONTROLSTATEF *state) PURE;
    STDMETHOD(SetControlItemState)(THIS_ DWORD id, DWORD item, CDCONTROLSTATEF state) PURE;
    STDMETHOD(GetSelectedControlItem)(THIS_ DWORD id, DWORD *item) PURE;
    STDMETHOD(SetSelectedControlItem)(THIS_ DWORD id, DWORD item) PURE;
    STDMETHOD(StartVisualGroup)(THIS_ DWORD id, LPCWSTR label) PURE;
    STDMETHOD(EndVisualGroup)(THIS) PURE;
    STDMETHOD(MakeProminent)(THIS_ DWORD id) PURE;
    STDMETHOD(SetControlItemText)(THIS_ DWORD id, DWORD item, LPCWSTR text) PURE;
};
#undef INTERFACE
#define INTERFACE IFileDialogControlEvents
DECLARE_INTERFACE_(IFileDialogControlEvents, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(OnItemSelected)(THIS_ IFileDialogCustomize *custom, DWORD id, DWORD item) PURE;
    STDMETHOD(OnButtonClicked)(THIS_ IFileDialogCustomize *custom, DWORD id) PURE;
    STDMETHOD(OnCheckButtonToggled)(THIS_ IFileDialogCustomize *custom, DWORD id, BOOL checked) PURE;
    STDMETHOD(OnControlActivating)(THIS_ IFileDialogCustomize *custom, DWORD id) PURE;
};
#undef INTERFACE
#define INTERFACE IOleWindow
DECLARE_INTERFACE_(IOleWindow, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetWindow)(THIS_ HWND *hwnd) PURE;
    STDMETHOD(ContextSensitiveHelp)(THIS_ BOOL enter) PURE;
};
#undef INTERFACE
#define INTERFACE IPropertyStore
DECLARE_INTERFACE_(IPropertyStore, IUnknown) {
#ifndef __cplusplus
    STDMETHOD(QueryInterface)(THIS_ REFIID riid, void **out) PURE;
    STDMETHOD_(ULONG, AddRef)(THIS) PURE;
    STDMETHOD_(ULONG, Release)(THIS) PURE;
#endif
    STDMETHOD(GetCount)(THIS_ DWORD *count) PURE;
    STDMETHOD(GetAt)(THIS_ DWORD index, PROPERTYKEY *key) PURE;
    STDMETHOD(GetValue)(THIS_ REFPROPERTYKEY key, PROPVARIANT *value) PURE;
    STDMETHOD(SetValue)(THIS_ REFPROPERTYKEY key, REFPROPVARIANT value) PURE;
    STDMETHOD(Commit)(THIS) PURE;
};
typedef IShellFolder *LPSHELLFOLDER;
typedef IEnumIDList *LPENUMIDLIST;
HRESULT WINAPI SHGetDataFromIDListW(IShellFolder *, PCUITEMID_CHILD, int, void *, int);
#define SHGetDataFromIDList SHGetDataFromIDListW
typedef IContextMenu *LPCONTEXTMENU;
HRESULT WINAPI SHGetDesktopFolder(IShellFolder **);
/* the item's parent folder; its last ID is the item's own list */
HRESULT WINAPI SHBindToParent(LPCITEMIDLIST, REFIID, void **, LPCITEMIDLIST *);
HRESULT WINAPI SHGetMalloc(IMalloc **);
HRESULT WINAPI SHCreateStdEnumFmtEtc(UINT, const FORMATETC *, IEnumFORMATETC **);
#define CFSTR_SHELLIDLIST TEXT("Shell IDList Array")
#define CFSTR_FILENAMEW TEXT("FileNameW")
#define CFSTR_PREFERREDDROPEFFECT TEXT("Preferred DropEffect")
#define CFSTR_PERFORMEDDROPEFFECT TEXT("Performed DropEffect")
#define CFSTR_LOGICALPERFORMEDDROPEFFECT TEXT("Logical Performed DropEffect")
#define CFSTR_FILEDESCRIPTORW TEXT("FileGroupDescriptorW")
#define CFSTR_FILECONTENTS TEXT("FileContents")
#ifdef UNICODE
#define SHGetFolderPath SHGetFolderPathW
#define SHGetSpecialFolderPath SHGetSpecialFolderPathW
#define SHGetPathFromIDList SHGetPathFromIDListW
#define SHBrowseForFolder SHBrowseForFolderW
#define BROWSEINFO BROWSEINFOW
#define LPBROWSEINFO LPBROWSEINFOW
#define BFFM_SETSELECTION BFFM_SETSELECTIONW
#define BFFM_SETSTATUSTEXT BFFM_SETSTATUSTEXTW
#else
#define SHGetFolderPath SHGetFolderPathA
#define SHGetSpecialFolderPath SHGetSpecialFolderPathA
#define SHGetPathFromIDList SHGetPathFromIDListA
#define SHBrowseForFolder SHBrowseForFolderA
#define BROWSEINFO BROWSEINFOA
#define LPBROWSEINFO LPBROWSEINFOA
#define BFFM_SETSELECTION BFFM_SETSELECTIONA
#endif
#ifdef __cplusplus
}
#endif
/* C++: the interfaces' IIDs by type (objbase.h's zdos_iid) */
#if defined(__cplusplus) && !defined(RC_INVOKED)
extern "C++" {
ZDOS_IID(IShellItem, IID_IShellItem)
ZDOS_IID(IShellItemArray, IID_IShellItemArray)
ZDOS_IID(IExplorerCommand, IID_IExplorerCommand)
ZDOS_IID(IEnumExplorerCommand, IID_IEnumExplorerCommand)
ZDOS_IID(IModalWindow, IID_IModalWindow)
ZDOS_IID(IFileDialog, IID_IFileDialog)
ZDOS_IID(IFileOpenDialog, IID_IFileOpenDialog)
ZDOS_IID(IFileSaveDialog, IID_IFileSaveDialog)
ZDOS_IID(IFileDialogEvents, IID_IFileDialogEvents)
ZDOS_IID(IFileDialogCustomize, IID_IFileDialogCustomize)
ZDOS_IID(IFileDialogControlEvents, IID_IFileDialogControlEvents)
ZDOS_IID(IOleWindow, IID_IOleWindow)
ZDOS_IID(IShellLinkW, IID_IShellLinkW)
ZDOS_IID(IPropertyStore, IID_IPropertyStore)
ZDOS_IID(ITaskbarList, IID_ITaskbarList)
ZDOS_IID(ITaskbarList2, IID_ITaskbarList2)
ZDOS_IID(ITaskbarList3, IID_ITaskbarList3)
ZDOS_IID(IShellFolder, IID_IShellFolder)
ZDOS_IID(IEnumIDList, IID_IEnumIDList)
ZDOS_IID(IContextMenu, IID_IContextMenu)
ZDOS_IID(IContextMenu2, IID_IContextMenu2)
ZDOS_IID(IContextMenu3, IID_IContextMenu3)
ZDOS_IID(IShellExtInit, IID_IShellExtInit)
ZDOS_IID(IShellIcon, IID_IShellIcon)
}
#endif

