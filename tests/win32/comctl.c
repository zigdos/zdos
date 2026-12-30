/* COMCTL: COMCTL.ZDL as programs use it, run under ZWIN: a list view
   (a file manager's details; its header, cells, custom draw, owner
   data), a tree view (folders), bars, progress,
   trackbars, up-downs, tabs, their notices to the parent; image lists
   (in a stream too); subclassing the modern way; a task dialog
   answered by its callback */
#include <windows.h>
#include <commctrl.h>
#include <objidl.h>
#include <commoncontrols.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program: its windows under ZWIN */

static HINSTANCE inst;

/* THE PARENT: the notices it got, by code */
#define NOTES_MAX 128
static UINT notes[NOTES_MAX];
static NMLISTVIEW last_lv;
static DWORD_PTR last_part;
static int nnotes;

static LRESULT CALLBACK parent_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_NOTIFY && nnotes < NOTES_MAX) {
        NMHDR *n = (NMHDR *)l;
        notes[nnotes++] = n->code;
        if (n->code == LVN_ITEMCHANGED)
            last_lv = *(NMLISTVIEW *)l;
        if (n->idFrom == 3 && (n->code == NM_CLICK || n->code == NM_DBLCLK))
            last_part = ((NMMOUSE *)l)->dwItemSpec;
    }
    return DefWindowProcW(h, m, w, l);
}

static int noted(UINT code) {
    for (int i = 0; i < nnotes; i++)
        if (notes[i] == code)
            return i;
    return -1;
}

static HWND parent(void) {
    return CreateWindowExW(0, L"WTParent", L"WT", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 40, 40, 500, 400, NULL, NULL, inst, NULL);
}

/* A LIST VIEW: columns, items, text, sorting, finding, selecting */
static int CALLBACK by_param_down(LPARAM a, LPARAM b, LPARAM sort) {
    (void)sort;
    return (int)(b - a);
}

static const char *list_view(void) {
    HWND p = parent();
    HWND lv = CreateWindowExW(0, WC_LISTVIEWW, L"", WS_CHILD | WS_VISIBLE | LVS_REPORT | LVS_SHOWSELALWAYS, 0, 0, 400, 300, p,
                              (HMENU)1, inst, NULL);
    CHECK(lv != NULL, "a list view");
    LVCOLUMNW col = {LVCF_TEXT | LVCF_WIDTH};
    col.cx = 100;
    col.pszText = L"Name";
    CHECK(SendMessageW(lv, LVM_INSERTCOLUMNW, 0, (LPARAM)&col) == 0, "LVM_INSERTCOLUMNW");
    col.pszText = L"Size";
    SendMessageW(lv, LVM_INSERTCOLUMNW, 1, (LPARAM)&col);
    const WCHAR *names[3] = {L"alpha.txt", L"beta.zip", L"gamma.png"};
    for (int i = 0; i < 3; i++) {
        LVITEMW it = {LVIF_TEXT | LVIF_PARAM};
        it.iItem = i;
        it.pszText = (LPWSTR)names[i];
        it.lParam = i + 1;
        CHECK(SendMessageW(lv, LVM_INSERTITEMW, 0, (LPARAM)&it) == i, "LVM_INSERTITEMW %d", i);
        it.mask = LVIF_TEXT;
        it.iSubItem = 1;
        it.pszText = L"12 KB";
        CHECK(SendMessageW(lv, LVM_SETITEMW, 0, (LPARAM)&it), "a subitem's text");
    }
    CHECK(SendMessageW(lv, LVM_GETITEMCOUNT, 0, 0) == 3, "LVM_GETITEMCOUNT");
    WCHAR s[32];
    LVITEMW get = {0};
    get.iSubItem = 1;
    get.pszText = s;
    get.cchTextMax = 32;
    CHECK(SendMessageW(lv, LVM_GETITEMTEXTW, 2, (LPARAM)&get) == 5 && wcscmp(s, L"12 KB") == 0, "LVM_GETITEMTEXTW");
    CHECK(SendMessageW(lv, LVM_SORTITEMS, 0, (LPARAM)by_param_down), "LVM_SORTITEMS");
    get.iSubItem = 0;
    SendMessageW(lv, LVM_GETITEMTEXTW, 0, (LPARAM)&get);
    CHECK(wcscmp(s, L"gamma.png") == 0, "sorted: %ls first", s);
    LVFINDINFOW fi = {LVFI_STRING};
    fi.psz = L"beta.zip";
    CHECK(SendMessageW(lv, LVM_FINDITEMW, -1, (LPARAM)&fi) == 1, "LVM_FINDITEMW");
    nnotes = 0;
    LVITEMW st = {0};
    st.stateMask = LVIS_SELECTED | LVIS_FOCUSED;
    st.state = LVIS_SELECTED | LVIS_FOCUSED;
    CHECK(SendMessageW(lv, LVM_SETITEMSTATE, 2, (LPARAM)&st), "LVM_SETITEMSTATE");
    CHECK(noted(LVN_ITEMCHANGED) >= 0 && last_lv.iItem == 2 && (last_lv.uNewState & LVIS_SELECTED), "LVN_ITEMCHANGED");
    CHECK(SendMessageW(lv, LVM_GETNEXTITEM, -1, LVNI_SELECTED) == 2 && SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 1,
          "the selection");
    nnotes = 0;
    CHECK(SendMessageW(lv, LVM_DELETEITEM, 0, 0) && SendMessageW(lv, LVM_GETITEMCOUNT, 0, 0) == 2 && noted(LVN_DELETEITEM) >= 0,
          "LVM_DELETEITEM, LVN_DELETEITEM");
    DestroyWindow(p);
    return NULL;
}

static HWND report(HWND p, DWORD style) {
    HWND lv = CreateWindowExW(0, WC_LISTVIEWW, L"", WS_CHILD | WS_VISIBLE | LVS_REPORT | style, 0, 0, 400, 300, p, (HMENU)1,
                              inst, NULL);
    LVCOLUMNW col = {LVCF_TEXT | LVCF_WIDTH | LVCF_FMT};
    col.cx = 120;
    col.pszText = L"Name";
    SendMessageW(lv, LVM_INSERTCOLUMNW, 0, (LPARAM)&col);
    col.cx = 80;
    col.fmt = LVCFMT_RIGHT;
    col.pszText = L"Size";
    SendMessageW(lv, LVM_INSERTCOLUMNW, 1, (LPARAM)&col);
    if (style & LVS_OWNERDATA)
        return lv;
    for (int i = 0; i < 3; i++) {
        LVITEMW it = {LVIF_TEXT};
        it.iItem = i;
        it.pszText = L"name";
        SendMessageW(lv, LVM_INSERTITEMW, 0, (LPARAM)&it);
        it.iSubItem = 1;
        it.pszText = L"12";
        SendMessageW(lv, LVM_SETITEMW, 0, (LPARAM)&it);
    }
    return lv;
}

/* A LIST VIEW'S HEADER: the columns its items; sort arrows, widths
   either way, a click on a title */
static const char *list_header(void) {
    HWND p = parent();
    HWND lv = report(p, 0);
    HWND hd = (HWND)SendMessageW(lv, LVM_GETHEADER, 0, 0);
    CHECK(hd != NULL, "LVM_GETHEADER");
    WCHAR s[32];
    GetClassNameW(hd, s, 32);
    CHECK(_wcsicmp(s, WC_HEADERW) == 0, "the header's class: %ls", s);
    CHECK(Header_GetItemCount(hd) == 2, "HDM_GETITEMCOUNT");
    HDITEMW it = {HDI_TEXT | HDI_WIDTH | HDI_FORMAT};
    it.pszText = s;
    it.cchTextMax = 32;
    CHECK(Header_GetItem(hd, 1, &it) && wcscmp(s, L"Size") == 0 && it.cxy == 80 && (it.fmt & HDF_JUSTIFYMASK) == HDF_RIGHT,
          "HDM_GETITEM: %ls %d %x", s, it.cxy, it.fmt);
    it.mask = HDI_FORMAT;
    it.fmt |= HDF_SORTUP;
    nnotes = 0;
    CHECK(Header_SetItem(hd, 1, &it), "HDM_SETITEM");
    CHECK(noted(HDN_ITEMCHANGINGW) >= 0 && noted(HDN_ITEMCHANGEDW) >= 0, "HDN_ITEMCHANGING, HDN_ITEMCHANGED passed on");
    LVCOLUMNW col = {LVCF_FMT};
    col.fmt = LVCFMT_CENTER;
    SendMessageW(lv, LVM_SETCOLUMNW, 1, (LPARAM)&col);
    it.fmt = 0;
    Header_GetItem(hd, 1, &it);
    CHECK((it.fmt & HDF_SORTUP) && (it.fmt & HDF_JUSTIFYMASK) == HDF_CENTER, "the format after LVM_SETCOLUMN: %x", it.fmt);
    it.mask = HDI_WIDTH;
    it.cxy = 150;
    Header_SetItem(hd, 0, &it);
    CHECK(SendMessageW(lv, LVM_GETCOLUMNWIDTH, 0, 0) == 150, "the column's width after HDM_SETITEM");
    SendMessageW(lv, LVM_SETCOLUMNWIDTH, 1, 90);
    RECT r;
    CHECK(Header_GetItemRect(hd, 1, &r) && r.left == 150 && r.right == 240, "HDM_GETITEMRECT: %ld %ld", r.left, r.right);
    HDHITTESTINFO ht = {{200, 5}};
    CHECK(SendMessageW(hd, HDM_HITTEST, 0, (LPARAM)&ht) == 1 && (ht.flags & HHT_ONHEADER), "HDM_HITTEST: %d %x", ht.iItem,
          ht.flags);
    RECT rc = {0, 0, 400, 300};
    WINDOWPOS wp = {0};
    HDLAYOUT lay = {&rc, &wp};
    CHECK(Header_Layout(hd, &lay) && wp.cy > 0 && rc.top == wp.cy, "HDM_LAYOUT: %d", wp.cy);
    /* the mouse on a title, as the header gets it: */
    nnotes = 0;
    SendMessageW(hd, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(200, 5));
    SendMessageW(hd, WM_LBUTTONUP, 0, MAKELPARAM(200, 5));
    CHECK(noted(HDN_ITEMCLICKW) >= 0 && noted(LVN_COLUMNCLICK) >= 0, "HDN_ITEMCLICK, LVN_COLUMNCLICK");
    DestroyWindow(p);
    return NULL;
}

/* REPORT VIEW PARTS: a cell rectangle, a cell hit, the origin */
static const char *list_parts(void) {
    HWND p = parent();
    HWND lv = report(p, 0);
    RECT cell, row, label;
    cell.top = 1;
    cell.left = LVIR_BOUNDS;
    CHECK(SendMessageW(lv, LVM_GETSUBITEMRECT, 1, (LPARAM)&cell), "LVM_GETSUBITEMRECT");
    row.left = LVIR_BOUNDS;
    CHECK(SendMessageW(lv, LVM_GETITEMRECT, 1, (LPARAM)&row), "LVM_GETITEMRECT");
    CHECK(cell.right - cell.left == 80 && cell.top == row.top && cell.bottom == row.bottom, "the cell: %ld..%ld, %ld..%ld",
          cell.left, cell.right, cell.top, cell.bottom);
    label.top = 0;
    label.left = LVIR_LABEL;
    CHECK(SendMessageW(lv, LVM_GETSUBITEMRECT, 1, (LPARAM)&label) && label.right == cell.left,
          "column 0's label to column 1: %ld %ld", label.right, cell.left);
    LVHITTESTINFO hi = {0};
    hi.pt.x = cell.left + 5;
    hi.pt.y = cell.top + 2;
    CHECK(SendMessageW(lv, LVM_SUBITEMHITTEST, 0, (LPARAM)&hi) == 1 && hi.iItem == 1 && hi.iSubItem == 1 && (hi.flags & LVHT_ONITEM),
          "LVM_SUBITEMHITTEST: %d %d %x", hi.iItem, hi.iSubItem, hi.flags);
    POINT o;
    CHECK(!SendMessageW(lv, LVM_GETORIGIN, 0, (LPARAM)&o), "LVM_GETORIGIN: none in report view");
    DestroyWindow(p);
    return NULL;
}

/* OWNER DATA: a million items, no room kept; their selection; a
   column sized by the rows shown */
static const char *owner_data(void) {
    HWND p = parent();
    HWND lv = report(p, LVS_OWNERDATA);
    CHECK(SendMessageW(lv, LVM_SETITEMCOUNT, 1000000, LVSICF_NOSCROLL) && SendMessageW(lv, LVM_GETITEMCOUNT, 0, 0) == 1000000,
          "LVM_SETITEMCOUNT");
    LVITEMW st = {0};
    st.stateMask = LVIS_SELECTED | LVIS_FOCUSED;
    st.state = LVIS_SELECTED | LVIS_FOCUSED;
    SendMessageW(lv, LVM_SETITEMSTATE, 500000, (LPARAM)&st);
    CHECK(SendMessageW(lv, LVM_GETNEXTITEM, -1, LVNI_SELECTED) == 500000 && SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 1 &&
              SendMessageW(lv, LVM_GETNEXTITEM, -1, LVNI_FOCUSED) == 500000,
          "one selected");
    st.stateMask = LVIS_SELECTED;
    SendMessageW(lv, LVM_SETITEMSTATE, -1, (LPARAM)&st);
    CHECK(SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 1000000, "all selected");
    st.state = 0;
    SendMessageW(lv, LVM_SETITEMSTATE, 500, (LPARAM)&st);
    CHECK(SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 999999 && !SendMessageW(lv, LVM_GETITEMSTATE, 500, LVIS_SELECTED) &&
              SendMessageW(lv, LVM_GETITEMSTATE, 501, LVIS_SELECTED),
          "one inside the selection cleared");
    SendMessageW(lv, LVM_SETITEMSTATE, -1, (LPARAM)&st);
    CHECK(SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 0, "none selected");
    st.state = LVIS_SELECTED;
    SendMessageW(lv, LVM_SETITEMSTATE, 5, (LPARAM)&st);
    SendMessageW(lv, LVM_SETITEMSTATE, 50, (LPARAM)&st);
    SendMessageW(lv, LVM_SETITEMCOUNT, 10, 0);
    CHECK(SendMessageW(lv, LVM_GETSELECTEDCOUNT, 0, 0) == 1 && SendMessageW(lv, LVM_GETITEMSTATE, 5, LVIS_SELECTED),
          "the selection within the new count");
    SendMessageW(lv, LVM_SETITEMCOUNT, 1000000, 0);
    nnotes = 0;
    SendMessageW(lv, LVM_SETCOLUMNWIDTH, 0, LVSCW_AUTOSIZE);
    int asked = 0;
    for (int i = 0; i < nnotes; i++)
        asked += notes[i] == LVN_GETDISPINFOW;
    CHECK(asked > 0 && asked < 100, "LVSCW_AUTOSIZE asked for %d texts", asked);
    DestroyWindow(p);
    return NULL;
}

/* CUSTOM DRAW: the list, each item, each cell asked of the parent */
static int cd_pre, cd_item, cd_sub, cd_post;

static LRESULT CALLBACK draw_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_NOTIFY && ((NMHDR *)l)->code == NM_CUSTOMDRAW) {
        NMLVCUSTOMDRAW *cd = (NMLVCUSTOMDRAW *)l;
        switch (cd->nmcd.dwDrawStage) {
        case CDDS_PREPAINT:
            cd_pre++;
            return CDRF_NOTIFYITEMDRAW | CDRF_NOTIFYPOSTPAINT;
        case CDDS_ITEMPREPAINT:
            cd_item++;
            return CDRF_NOTIFYSUBITEMDRAW;
        case CDDS_ITEMPREPAINT | CDDS_SUBITEM:
            cd_sub += cd->iSubItem == 1;
            cd->clrText = RGB(200, 0, 0);
            return CDRF_NEWFONT;
        case CDDS_POSTPAINT:
            cd_post++;
            return CDRF_DODEFAULT;
        }
        return CDRF_DODEFAULT;
    }
    return DefWindowProcW(h, m, w, l);
}

static const char *custom_draw(void) {
    HWND p = CreateWindowExW(0, L"WTDraw", L"WT", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 40, 40, 500, 400, NULL, NULL, inst, NULL);
    HWND lv = report(p, 0);
    cd_pre = cd_item = cd_sub = cd_post = 0;
    InvalidateRect(lv, NULL, TRUE);
    UpdateWindow(lv);
    for (int i = 0; i < 20 && cd_post == 0; i++) {
        MSG m;
        while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE))
            DispatchMessageW(&m);
        Sleep(50);
    }
    CHECK(cd_pre > 0 && cd_item >= 3 && cd_sub >= 3 && cd_post > 0, "NM_CUSTOMDRAW: %d, items %d, cells %d, after %d", cd_pre,
          cd_item, cd_sub, cd_post);
    DestroyWindow(p);
    return NULL;
}

/* THE STANDARD TOOLBAR PICTURES (HINST_COMMCTRL) */
static const char *toolbar_pictures(void) {
    HWND p = parent();
    HWND tb = CreateWindowExW(0, TOOLBARCLASSNAMEW, L"", WS_CHILD | WS_VISIBLE | TBSTYLE_FLAT, 0, 0, 0, 0, p, (HMENU)4, inst, NULL);
    SendMessageW(tb, TB_BUTTONSTRUCTSIZE, sizeof(TBBUTTON), 0);
    TBADDBITMAP ab = {HINST_COMMCTRL, IDB_STD_SMALL_COLOR};
    CHECK(SendMessageW(tb, TB_ADDBITMAP, 0, (LPARAM)&ab) == 0, "TB_ADDBITMAP");
    HIMAGELIST il = (HIMAGELIST)SendMessageW(tb, TB_GETIMAGELIST, 0, 0);
    int cx = 0, cy = 0;
    CHECK(il && ImageList_GetImageCount(il) >= STD_PRINT + 1 && ImageList_GetIconSize(il, &cx, &cy) && cx == 16 && cy == 16,
          "the pictures: %d of %dx%d", il ? ImageList_GetImageCount(il) : 0, cx, cy);
    IMAGEINFO ii;
    BITMAP bm;
    CHECK(ImageList_GetImageInfo(il, STD_FILESAVE, &ii) && GetObjectW(ii.hbmImage, sizeof bm, &bm), "STD_FILESAVE's bitmap");
    if (bm.bmBits && bm.bmBitsPixel == 32) {
        int seen = 0;
        for (int y = ii.rcImage.top; y < ii.rcImage.bottom; y++)
            for (int x = ii.rcImage.left; x < ii.rcImage.right; x++)
                seen += (((DWORD *)bm.bmBits)[y * bm.bmWidth + x] >> 24) != 0;
        CHECK(seen > 64, "STD_FILESAVE drawn: %d pixels", seen);
    }
    DestroyWindow(p);
    return NULL;
}

/* A picture without text in the middle of its button (TBSTYLE_LIST) */
static const char *toolbar_middle(void) {
    HWND p = parent();
    HWND tb = CreateWindowExW(0, TOOLBARCLASSNAMEW, L"", WS_CHILD | WS_VISIBLE | TBSTYLE_FLAT | TBSTYLE_LIST, 0, 0, 0, 0, p,
                              (HMENU)4, inst, NULL);
    SendMessageW(tb, TB_BUTTONSTRUCTSIZE, sizeof(TBBUTTON), 0);
    HDC dc = GetDC(tb);
    HDC mem = CreateCompatibleDC(dc);
    HBITMAP red = CreateCompatibleBitmap(dc, 16, 16);
    HGDIOBJ old = SelectObject(mem, red);
    HBRUSH brush = CreateSolidBrush(RGB(255, 0, 0));
    RECT all = {0, 0, 16, 16};
    FillRect(mem, &all, brush);
    DeleteObject(brush);
    SelectObject(mem, old);
    DeleteDC(mem);
    HIMAGELIST il = ImageList_Create(16, 16, ILC_COLOR24, 1, 1);
    CHECK(ImageList_Add(il, red, NULL) == 0, "ImageList_Add");
    SendMessageW(tb, TB_SETIMAGELIST, 0, (LPARAM)il);
    TBBUTTON b = {0, 101, TBSTATE_ENABLED, BTNS_BUTTON | BTNS_AUTOSIZE, {0}, 0, 0};
    CHECK(SendMessageW(tb, TB_ADDBUTTONSW, 1, (LPARAM)&b), "TB_ADDBUTTONSW");
    SendMessageW(tb, TB_AUTOSIZE, 0, 0);
    UpdateWindow(tb);
    RECT r;
    SendMessageW(tb, TB_GETITEMRECT, 0, (LPARAM)&r);
    int first = -1, last = -1;
    for (int x = r.left; x < r.right; x++)
        if (GetPixel(dc, x, (r.top + r.bottom) / 2) == RGB(255, 0, 0)) {
            if (first < 0)
                first = x;
            last = x;
        }
    ReleaseDC(tb, dc);
    int left = first - r.left, right = r.right - 1 - last;
    CHECK(first >= 0 && last - first == 15 && abs(left - right) <= 1, "%d pixels left, %d right", left, right);
    DestroyWindow(p);
    ImageList_Destroy(il);
    DeleteObject(red);
    return NULL;
}

/* A TREE VIEW: folders inserted, expanded, selected; their notices */
static const char *tree_view(void) {
    HWND p = parent();
    HWND tv = CreateWindowExW(0, WC_TREEVIEWW, L"", WS_CHILD | WS_VISIBLE | TVS_HASBUTTONS | TVS_HASLINES, 0, 0, 300, 300, p,
                              (HMENU)2, inst, NULL);
    CHECK(tv != NULL, "a tree view");
    TVINSERTSTRUCTW ins = {0};
    ins.hParent = TVI_ROOT;
    ins.hInsertAfter = TVI_LAST;
    ins.item.mask = TVIF_TEXT | TVIF_CHILDREN;
    ins.item.pszText = L"C:\\";
    ins.item.cChildren = 1;
    HTREEITEM root = (HTREEITEM)SendMessageW(tv, TVM_INSERTITEMW, 0, (LPARAM)&ins);
    ins.hParent = root;
    ins.item.cChildren = 0;
    ins.item.pszText = L"APPS";
    HTREEITEM apps = (HTREEITEM)SendMessageW(tv, TVM_INSERTITEMW, 0, (LPARAM)&ins);
    ins.item.pszText = L"SYSTEM";
    HTREEITEM sys = (HTREEITEM)SendMessageW(tv, TVM_INSERTITEMW, 0, (LPARAM)&ins);
    CHECK(root && apps && sys && SendMessageW(tv, TVM_GETCOUNT, 0, 0) == 3, "TVM_INSERTITEMW");
    CHECK((HTREEITEM)SendMessageW(tv, TVM_GETNEXTITEM, TVGN_CHILD, (LPARAM)root) == apps &&
              (HTREEITEM)SendMessageW(tv, TVM_GETNEXTITEM, TVGN_NEXT, (LPARAM)apps) == sys &&
              (HTREEITEM)SendMessageW(tv, TVM_GETNEXTITEM, TVGN_PARENT, (LPARAM)sys) == root,
          "TVM_GETNEXTITEM");
    nnotes = 0;
    CHECK(SendMessageW(tv, TVM_EXPAND, TVE_EXPAND, (LPARAM)root), "TVM_EXPAND");
    int a = noted(TVN_ITEMEXPANDINGW), b = noted(TVN_ITEMEXPANDEDW);
    CHECK(a >= 0 && b > a, "TVN_ITEMEXPANDING then TVN_ITEMEXPANDED");
    CHECK(SendMessageW(tv, TVM_GETITEMSTATE, (WPARAM)root, TVIS_EXPANDED) & TVIS_EXPANDED, "expanded");
    nnotes = 0;
    CHECK(SendMessageW(tv, TVM_SELECTITEM, TVGN_CARET, (LPARAM)sys), "TVM_SELECTITEM");
    a = noted(TVN_SELCHANGINGW);
    b = noted(TVN_SELCHANGEDW);
    CHECK(a >= 0 && b > a, "TVN_SELCHANGING then TVN_SELCHANGED");
    CHECK((HTREEITEM)SendMessageW(tv, TVM_GETNEXTITEM, TVGN_CARET, 0) == sys, "the selected item");
    WCHAR s[16];
    TVITEMW it = {TVIF_TEXT};
    it.hItem = sys;
    it.pszText = s;
    it.cchTextMax = 16;
    CHECK(SendMessageW(tv, TVM_GETITEMW, 0, (LPARAM)&it) && wcscmp(s, L"SYSTEM") == 0, "TVM_GETITEMW");
    CHECK(SendMessageW(tv, TVM_DELETEITEM, 0, (LPARAM)apps) && SendMessageW(tv, TVM_GETCOUNT, 0, 0) == 2, "TVM_DELETEITEM");
    DestroyWindow(p);
    return NULL;
}

/* BARS AND SMALL CONTROLS: a status bar's parts, a toolbar's buttons,
   progress, a trackbar, an up-down, tabs */
static const char *bars(void) {
    HWND p = parent();
    HWND sb = CreateWindowExW(0, STATUSCLASSNAMEW, L"", WS_CHILD | WS_VISIBLE, 0, 0, 0, 0, p, (HMENU)3, inst, NULL);
    int parts[3] = {100, 200, -1};
    CHECK(sb && SendMessageW(sb, SB_SETPARTS, 3, (LPARAM)parts), "SB_SETPARTS");
    CHECK(SendMessageW(sb, SB_GETPARTS, 0, 0) == 3, "SB_GETPARTS");
    CHECK(SendMessageW(sb, SB_SETTEXTW, 1, (LPARAM)L"Ln 1, Col 2"), "SB_SETTEXTW");
    nnotes = 0;
    SendMessageW(sb, WM_LBUTTONUP, 0, MAKELPARAM(150, 5));
    CHECK(noted(NM_CLICK) >= 0 && last_part == 1, "a status bar click tells its part");
    SendMessageW(sb, WM_LBUTTONDBLCLK, MK_LBUTTON, MAKELPARAM(50, 5));
    CHECK(noted(NM_DBLCLK) >= 0 && last_part == 0, "a double click too");
    int narrow[3] = {-150, 60, 200};
    RECT pr;
    SendMessageW(sb, SB_SETPARTS, 3, (LPARAM)narrow);
    CHECK(SendMessageW(sb, SB_GETRECT, 0, (LPARAM)&pr) && pr.right == pr.left, "a status bar part left of the bar is empty");
    CHECK(SendMessageW(sb, SB_GETRECT, 1, (LPARAM)&pr) && pr.left == 0 && pr.right == 60, "the part after it starts at the bar");
    SendMessageW(sb, SB_SETPARTS, 3, (LPARAM)parts);
    WCHAR s[32];
    CHECK(LOWORD(SendMessageW(sb, SB_GETTEXTW, 1, (LPARAM)s)) == 11 && wcscmp(s, L"Ln 1, Col 2") == 0, "SB_GETTEXTW");
    HWND tb = CreateWindowExW(0, TOOLBARCLASSNAMEW, L"", WS_CHILD | WS_VISIBLE | TBSTYLE_FLAT, 0, 0, 0, 0, p, (HMENU)4, inst, NULL);
    SendMessageW(tb, TB_BUTTONSTRUCTSIZE, sizeof(TBBUTTON), 0);
    TBBUTTON b[2] = {{0, 101, TBSTATE_ENABLED, BTNS_BUTTON, {0}, 0, 0}, {1, 102, TBSTATE_ENABLED, BTNS_CHECK, {0}, 0, 0}};
    CHECK(SendMessageW(tb, TB_ADDBUTTONSW, 2, (LPARAM)b) && SendMessageW(tb, TB_BUTTONCOUNT, 0, 0) == 2, "TB_ADDBUTTONSW");
    CHECK(SendMessageW(tb, TB_CHECKBUTTON, 102, TRUE) && SendMessageW(tb, TB_ISBUTTONCHECKED, 102, 0), "TB_CHECKBUTTON");
    CHECK(SendMessageW(tb, TB_ENABLEBUTTON, 101, FALSE) && !SendMessageW(tb, TB_ISBUTTONENABLED, 101, 0), "TB_ENABLEBUTTON");
    CHECK(SendMessageW(tb, TB_GETPADDING, 0, 0) == MAKELPARAM(7, 6), "TB_GETPADDING");
    SendMessageW(tb, TB_SETBITMAPSIZE, 0, MAKELPARAM(24, 24));
    SendMessageW(tb, TB_SETBUTTONSIZE, 0, MAKELPARAM(24, 24));
    CHECK(SendMessageW(tb, TB_GETBUTTONSIZE, 0, 0) == MAKELPARAM(31, 30), "a button is never smaller than its image and padding");
    HWND pb = CreateWindowExW(0, PROGRESS_CLASSW, L"", WS_CHILD | WS_VISIBLE, 0, 50, 200, 20, p, NULL, inst, NULL);
    SendMessageW(pb, PBM_SETRANGE32, 0, 200);
    CHECK(SendMessageW(pb, PBM_SETPOS, 50, 0) == 0 && SendMessageW(pb, PBM_SETPOS, 120, 0) == 50 && SendMessageW(pb, PBM_GETPOS, 0, 0) == 120,
          "PBM_SETPOS returns the old position");
    CHECK(SendMessageW(pb, PBM_DELTAPOS, 10, 0) == 120 && SendMessageW(pb, PBM_GETPOS, 0, 0) == 130, "PBM_DELTAPOS");
    HWND tk = CreateWindowExW(0, TRACKBAR_CLASSW, L"", WS_CHILD | WS_VISIBLE, 0, 80, 200, 30, p, NULL, inst, NULL);
    SendMessageW(tk, TBM_SETRANGE, TRUE, MAKELPARAM(0, 10));
    SendMessageW(tk, TBM_SETPOS, TRUE, 7);
    CHECK(SendMessageW(tk, TBM_GETPOS, 0, 0) == 7 && SendMessageW(tk, TBM_GETRANGEMAX, 0, 0) == 10, "a trackbar");
    SendMessageW(tk, TBM_SETPOS, TRUE, 50);
    CHECK(SendMessageW(tk, TBM_GETPOS, 0, 0) == 10, "a trackbar's position kept in range");
    HWND ud = CreateWindowExW(0, UPDOWN_CLASSW, L"", WS_CHILD | WS_VISIBLE, 0, 120, 20, 30, p, NULL, inst, NULL);
    SendMessageW(ud, UDM_SETRANGE32, 1, 99);
    SendMessageW(ud, UDM_SETPOS32, 0, 42);
    BOOL err = TRUE;
    CHECK(SendMessageW(ud, UDM_GETPOS32, 0, (LPARAM)&err) == 42 && !err, "an up-down");
    HWND tab = CreateWindowExW(0, WC_TABCONTROLW, L"", WS_CHILD | WS_VISIBLE, 0, 160, 300, 100, p, (HMENU)5, inst, NULL);
    TCITEMW ti = {TCIF_TEXT};
    ti.pszText = L"General";
    SendMessageW(tab, TCM_INSERTITEMW, 0, (LPARAM)&ti);
    ti.pszText = L"Advanced";
    SendMessageW(tab, TCM_INSERTITEMW, 1, (LPARAM)&ti);
    CHECK(SendMessageW(tab, TCM_GETITEMCOUNT, 0, 0) == 2, "TCM_GETITEMCOUNT");
    CHECK(SendMessageW(tab, TCM_SETCURSEL, 1, 0) == 0 && SendMessageW(tab, TCM_GETCURSEL, 0, 0) == 1, "TCM_SETCURSEL");
    RECT r = {0, 0, 300, 100};
    SendMessageW(tab, TCM_ADJUSTRECT, FALSE, (LPARAM)&r);
    CHECK(r.top > 0 && r.bottom < 100, "TCM_ADJUSTRECT's page");
    DestroyWindow(p);
    return NULL;
}

/* IMAGE LISTS: a 32x16 strip (red, half-clear blue) added, drawn,
   written to a stream and read back */
static const char *image_lists(void) {
    BITMAPINFO bi = {{sizeof(BITMAPINFOHEADER), 32, -16, 1, 32, BI_RGB, 0, 0, 0, 0, 0}};
    DWORD *bits = NULL;
    HBITMAP hbm = CreateDIBSection(NULL, &bi, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
    CHECK(hbm && bits, "CreateDIBSection");
    for (int y = 0; y < 16; y++)
        for (int x = 0; x < 32; x++)
            bits[y * 32 + x] = x < 16 ? 0xFFFF0000 : (x < 24 ? 0xFF0000FF : 0x00000000);
    HIMAGELIST il = ImageList_Create(16, 16, ILC_COLOR32 | ILC_MASK, 2, 2);
    CHECK(il && ImageList_Add(il, hbm, NULL) == 0 && ImageList_GetImageCount(il) == 2, "ImageList_Add");
    DeleteObject(hbm);
    HICON icon = LoadIconW(NULL, (LPCWSTR)IDI_APPLICATION);
    CHECK(ImageList_ReplaceIcon(il, -1, icon) == 2 && ImageList_GetImageCount(il) == 3, "ImageList_ReplaceIcon appends");
    CHECK(ImageList_Remove(il, 2) && ImageList_GetImageCount(il) == 2, "ImageList_Remove");
    ImageList_SetOverlayImage(il, 1, 1);
    IStream *s = NULL;
    CreateStreamOnHGlobal(NULL, TRUE, &s);
    CHECK(ImageList_Write(il, s), "ImageList_Write");
    LARGE_INTEGER zero = {0};
    s->lpVtbl->Seek(s, zero, STREAM_SEEK_SET, NULL);
    HIMAGELIST back = ImageList_Read(s);
    s->lpVtbl->Release(s);
    int cx = 0, cy = 0;
    CHECK(back && ImageList_GetImageCount(back) == 2 && ImageList_GetIconSize(back, &cx, &cy) && cx == 16 && cy == 16, "ImageList_Read");
    HDC dc = CreateCompatibleDC(NULL);
    DWORD *px = NULL;
    BITMAPINFO bj = {{sizeof(BITMAPINFOHEADER), 16, -16, 1, 32, BI_RGB, 0, 0, 0, 0, 0}};
    HBITMAP canvas = CreateDIBSection(dc, &bj, DIB_RGB_COLORS, (void **)&px, NULL, 0);
    HGDIOBJ old = SelectObject(dc, canvas);
    DWORD got[2][4];
    HIMAGELIST lists[2] = {il, back};
    for (int k = 0; k < 2; k++)
        for (int i = 0; i < 2; i++) {
            for (int p = 0; p < 256; p++)
                px[p] = 0xFFFFFF;
            ImageList_Draw(lists[k], i, dc, 0, 0, ILD_NORMAL);
            GdiFlush();
            got[k][i * 2] = px[0] & 0xFFFFFF;
            got[k][i * 2 + 1] = px[15] & 0xFFFFFF;
        }
    SelectObject(dc, old);
    DeleteObject(canvas);
    DeleteDC(dc);
    CHECK(got[0][0] == 0xFF0000 && got[0][2] == 0x0000FF && got[0][3] == 0xFFFFFF, "the images drawn: %06lX",
          (unsigned long)got[0][2]);
    CHECK(memcmp(got[0], got[1], sizeof got[0]) == 0, "the images read back: %06lX", (unsigned long)got[1][2]);
    ImageList_Destroy(back);
    ImageList_Destroy(il);
    return NULL;
}

/* SUBCLASSING THE MODERN WAY; A TASK DIALOG */
static LRESULT CALLBACK subclass(HWND h, UINT m, WPARAM w, LPARAM l, UINT_PTR id, DWORD_PTR data) {
    if (m == WM_USER + 1)
        return (LRESULT)(id * 100 + data);
    return DefSubclassProc(h, m, w, l);
}

static HRESULT CALLBACK task_cb(HWND h, UINT n, WPARAM w, LPARAM l, LONG_PTR data) {
    (void)w, (void)l, (void)data;
    if (n == TDN_CREATED)
        PostMessageW(h, TDM_CLICK_BUTTON, IDNO, 0);
    return S_OK;
}

static const char *subclass_task(void) {
    HWND p = parent();
    HWND e = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE, 0, 0, 100, 20, p, NULL, inst, NULL);
    CHECK(SetWindowSubclass(e, subclass, 3, 7), "SetWindowSubclass");
    CHECK(SendMessageW(e, WM_USER + 1, 0, 0) == 307, "the subclass called");
    SetWindowTextW(e, L"through");
    WCHAR s[16];
    CHECK(GetWindowTextW(e, s, 16) == 7, "DefSubclassProc passing on");
    DWORD_PTR data = 0;
    CHECK(GetWindowSubclass(e, subclass, 3, &data) && data == 7, "GetWindowSubclass");
    CHECK(RemoveWindowSubclass(e, subclass, 3) && SendMessageW(e, WM_USER + 1, 0, 0) != 307, "RemoveWindowSubclass");
    DestroyWindow(p);
    TASKDIALOGCONFIG tc = {sizeof tc};
    tc.hInstance = inst;
    tc.pszWindowTitle = L"WT Task";
    tc.pszMainInstruction = L"Keep the file?";
    tc.dwCommonButtons = TDCBF_YES_BUTTON | TDCBF_NO_BUTTON;
    tc.pfCallback = task_cb;
    int button = 0;
    CHECK(TaskDialogIndirect(&tc, &button, NULL, NULL) == S_OK && button == IDNO, "TaskDialogIndirect: %d", button);
    return NULL;
}

/* AN IMAGE LIST THROUGH COM (CLSID_ImageList, IImageList2), and a
   handle's own interface */
static const char *image_list_com(void) {
    IImageList2 *il = NULL;
    CHECK(ImageList_CoCreateInstance(&CLSID_ImageList, NULL, &IID_IImageList2, (void **)&il) == S_OK && il,
          "ImageList_CoCreateInstance");
    CHECK(il->lpVtbl->Initialize(il, 24, 24, ILC_COLOR32 | ILC_MASK, 2, 2) == S_OK, "IImageList2::Initialize");
    HICON icon = LoadIconW(NULL, (LPCWSTR)IDI_APPLICATION);
    int i = -1, n = 0, cx = 0, cy = 0;
    CHECK(il->lpVtbl->ReplaceIcon(il, -1, icon, &i) == S_OK && i == 0, "ReplaceIcon: %d", i);
    CHECK(il->lpVtbl->GetImageCount(il, &n) == S_OK && n == 1 && il->lpVtbl->GetIconSize(il, &cx, &cy) == S_OK &&
              cx == 24,
          "count %d, size %d", n, cx);
    IImageList *copy = NULL;
    CHECK(il->lpVtbl->Clone(il, &IID_IImageList, (void **)&copy) == S_OK && copy, "Clone");
    CHECK(copy->lpVtbl->GetImageCount(copy, &n) == S_OK && n == 1, "the clone's count");
    copy->lpVtbl->Release(copy);
    il->lpVtbl->Release(il);
    HIMAGELIST h = ImageList_Create(16, 16, ILC_COLOR32, 1, 1);
    IImageList *q = NULL;
    CHECK(HIMAGELIST_QueryInterface(h, &IID_IImageList, (void **)&q) == S_OK && q &&
              q->lpVtbl->GetIconSize(q, &cx, &cy) == S_OK && cx == 16,
          "HIMAGELIST_QueryInterface");
    q->lpVtbl->Release(q);
    CHECK(ImageList_GetImageCount(h) == 0, "the list kept after Release");
    ImageList_Destroy(h);
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(list_view),        CASE(list_header),   CASE(list_parts), CASE(owner_data), CASE(custom_draw),
    CASE(toolbar_pictures), CASE(tree_view),     CASE(bars),       CASE(image_lists), CASE(subclass_task),
    CASE(image_list_com),   CASE(toolbar_middle),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)b, (void)c, (void)d;
    inst = a;
    INITCOMMONCONTROLSEX icc = {sizeof icc, ICC_WIN95_CLASSES | ICC_BAR_CLASSES | ICC_TAB_CLASSES};
    InitCommonControlsEx(&icc);
    CoInitialize(NULL);
    WNDCLASSEXW wc = {sizeof wc};
    wc.lpfnWndProc = parent_proc;
    wc.hInstance = inst;
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"WTParent";
    RegisterClassExW(&wc);
    wc.lpfnWndProc = draw_proc;
    wc.lpszClassName = L"WTDraw";
    RegisterClassExW(&wc);
    int r = wt_main("COMCTL", cases, COUNT(cases));
    CoUninitialize();
    return r;
}
