// CXXPATH: std::filesystem with ZDOS paths
#include "st.h"
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using P = fs::path;

#define SAME(expr, want)                                                  \
    do {                                                                  \
        std::string got_ = (expr);                                        \
        CHECK(got_ == (want), "%s: %s, not %s", #expr, got_.c_str(), want); \
    } while (0)

static const char *kinds() {
    for (const char *s : {"D:\\DOCS", "D:/", "/D:/X", "/D:", "/x", "\\x"})
        CHECK(P(s).is_absolute(), "%s is relative", s);
    for (const char *s : {"D:x", "D:", "x\\y", "a/b", ""})
        CHECK(P(s).is_relative(), "%s is absolute", s);
    return NULL;
}

static const char *parts() {
    SAME(P("D:\\A\\B.TXT").root_name().string(), "D:");
    SAME(P("D:\\A").root_path().string(), "D:\\");
    SAME(P("/D:/A").root_name().string(), "D:");
    SAME(P("/D:/A").root_path().string(), "/D:/");
    SAME(P("/A").root_path().string(), "/");
    SAME(P("A").root_path().string(), "");
    SAME(P("D:\\A\\B.TXT").parent_path().string(), "D:\\A");
    SAME(P("D:\\A").parent_path().string(), "D:\\");
    SAME(P("D:\\").parent_path().string(), "D:\\");
    SAME(P("/D:/A").parent_path().string(), "/D:/");
    SAME(P("/A").parent_path().string(), "/");
    SAME(P("D:\\A\\B.TXT").filename().string(), "B.TXT");
    SAME(P("D:\\A\\B.TXT").stem().string(), "B");
    SAME(P("D:\\A\\B.TXT").extension().string(), ".TXT");
    SAME(P("D:\\A\\B.TXT").relative_path().string(), "A\\B.TXT");
    SAME(P("D:").filename().string(), "");
    SAME(P("D:\\A\\B.TXT").replace_extension("MD").string(), "D:\\A\\B.MD");
    SAME(P("D:\\A\\B.TXT").replace_filename("C").string(), "D:\\A\\C");
    return NULL;
}

// The parts from the front and from the back, then joined again
static const char *walk() {
    const std::pair<const char *, std::vector<std::string>> cases[] = {
        {"D:\\A\\B.TXT", {"D:", "/", "A", "B.TXT"}}, {"/D:/A/B", {"D:", "/", "A", "B"}},
        {"D:\\", {"D:", "/"}}, {"/D:/", {"D:", "/"}}, {"D:", {"D:"}},
        {"D:A\\B", {"D:", "A", "B"}}, {"/A/B/", {"/", "A", "B", ""}}, {"A\\B", {"A", "B"}},
        {"//A", {"/", "A"}}, {"\\\\srv\\x", {"/", "srv", "x"}}, {"/", {"/"}}, {"", {}}, {"../a", {"..", "a"}}};
    for (const auto &[text, want] : cases) {
        P p(text), joined;
        std::vector<std::string> front, back;
        for (const auto &e : p) {
            front.push_back(e.string());
            joined /= e;
        }
        for (auto i = p.end(); i != p.begin();) back.push_back((--i)->string());
        std::reverse(back.begin(), back.end());
        CHECK(front == want, "%s: its parts from the front", text);
        CHECK(back == want, "%s: its parts from the back", text);
        CHECK(joined == p, "%s: joined again: %s", text, joined.string().c_str());
    }
    return NULL;
}

static const char *join() {
    SAME((P("D:\\A") / "B").string(), "D:\\A\\B");
    SAME((P("D:/A") / "B").string(), "D:/A/B");
    SAME((P("D:\\") / "B").string(), "D:\\B");
    SAME((P("A") / "B").string(), "A/B");
    SAME((P("/D:") / "B").string(), "/D:/B");
    SAME((P("D:\\A") / "C:\\B").string(), "C:\\B");
    SAME((P("D:\\A") / "/C:/B").string(), "/C:/B");
    SAME((P("D:\\A") / "/B").string(), "D:/B");
    SAME((P("A") / "/B").string(), "/B");
    SAME((P("D:\\A") / "D:B").string(), "D:\\A\\B");
    SAME((P("D:\\A") / "C:B").string(), "C:B");
    return NULL;
}

static const char *normal() {
    SAME(P("D:\\A\\..\\B\\.\\C").lexically_normal().string(), "D:/B/C");
    SAME(P("/D:/A/../B").lexically_normal().string(), "D:/B");
    SAME(P("D:\\..\\A").lexically_normal().string(), "D:/A");
    SAME(P("/a/./b/").lexically_normal().string(), "/a/b/");
    SAME(P("D:\\A\\B\\C").lexically_relative("D:/A").string(), "B/C");
    SAME(P("D:\\A").lexically_relative("C:\\A").string(), "");
    SAME(P("D:\\A\\B").generic_string(), "D:/A/B");
    SAME(P("D:\\A/B").make_preferred().string(), "D:/A/B");
    CHECK(P("D:\\A\\B") == P("D:/A/B"), "D:\\A\\B isn't D:/A/B");
    CHECK(hash_value(P("D:\\A\\B")) == hash_value(P("D:/A/B")), "their hashes differ");
    CHECK(P("/D:/A") == P("D:\\A") && hash_value(P("/D:/A")) == hash_value(P("D:\\A")), "/D:/A isn't D:\\A");
    SAME(P("/D:/A/B").lexically_relative("D:\\A").string(), "B");
    CHECK(P("D:/A") != P("C:/A") && P(L"D:\\A").wstring() == L"D:\\A", "other drives, wide characters");
    return NULL;
}

static const char *files_in(const P &root) {
    std::error_code ec;
    P old = fs::current_path();
    CHECK(old.is_absolute() && old.has_root_name(), "current_path: %s", old.string().c_str());
    fs::remove_all(root, ec);
    CHECK(fs::create_directories(root / "ONE" / "TWO") && fs::is_directory(root / "ONE\\TWO"), "create_directories in %s", root.string().c_str());
    P file = root / "ONE" / "X.TXT";
    std::ofstream(file) << "hello";
    CHECK(fs::file_size(file) == 5, "%s written", file.string().c_str());
    int n = 0;
    for (const auto &e : fs::recursive_directory_iterator(root)) {
        CHECK(e.path().is_absolute() && fs::exists(e.path()), "listed: %s", e.path().string().c_str());
        n++;
    }
    CHECK(n == 3, "%d entries, not 3", n);
    CHECK(fs::canonical(root / "ONE" / ".." / "ONE" / "X.TXT") == file, "canonical: %s", fs::canonical(root / "ONE/../ONE/X.TXT").string().c_str());
    CHECK(fs::weakly_canonical(root / "ONE" / "NEW" / "Y.TXT") == root / "ONE" / "NEW" / "Y.TXT", "weakly_canonical: %s",
          fs::weakly_canonical(root / "ONE" / "NEW" / "Y.TXT").string().c_str());
    fs::current_path(root);
    CHECK(fs::absolute("ONE/X.TXT") == file && fs::absolute(file) == file, "absolute: %s", fs::absolute("ONE/X.TXT").string().c_str());
    CHECK(fs::relative(file) == P("ONE/X.TXT"), "relative: %s", fs::relative(file).string().c_str());
    CHECK(fs::equivalent("ONE/X.TXT", file), "equivalent");
    fs::copy_file(file, root / "COPY.TXT");
    fs::rename(root / "COPY.TXT", root / "MOVED.TXT");
    CHECK(fs::file_size("MOVED.TXT") == 5 && !fs::exists("COPY.TXT"), "copy_file and rename");
    fs::current_path(old);
    CHECK(fs::remove_all(root) == 5 && !fs::exists(root), "remove_all");
    return NULL;
}

static const char *files() {
    P drive(std::string(1, st_drive) + ":\\");
    const char *r = NULL;
    try {
        for (const P &root : {drive / "CXXPATH", P("/") += drive / "CXXPATH", P("C:\\TEMP\\CXXPATH")})
            if (!r) r = files_in(root);
    } catch (const fs::filesystem_error &e) {
        return why("%s", e.what());
    }
    return r;
}

static const struct st_case cases[] = {CASE(kinds), CASE(parts), CASE(walk), CASE(join), CASE(normal), CASE(files)};

int main(int argc, char **argv) {
    (void)argc;
    return st_main(argv[0], "CXXPATH", cases, COUNT(cases));
}
