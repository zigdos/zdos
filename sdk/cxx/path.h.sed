# libc++'s <__filesystem/path.h> with ZDOS paths: D: is a root name, also
# as /D:, and \ is a separator too. zdos-cc makes the copy and checks that
# each ZDOS_EDIT is in it.

# __is_separator:
s|^  return __e == _ECharT('/');|  return __e == _ECharT('/') \|\| __e == _ECharT('\\\\'); /* ZDOS_EDIT 1 */|

# /=, append: Windows', but a path from / without a drive keeps this
# one's; joined by the separator in use:
/^  \/\/ appends$/{
n
s|^#  if .*|#  if 1 /* ZDOS_EDIT 2 */|
}
s#^    if (__p.is_absolute() || (!__p_root_name.empty() .*#    if (__p_root_name.empty() ? __p.is_absolute() \&\& !has_root_name()\
                              : __p.is_absolute() || __p_root_name != __string_view(root_name().__pn_)) { /* ZDOS_EDIT 3 */#
s|^      __pn_ += preferred_separator;|      __pn_ += __zdos_separator(__pn_); /* ZDOS_EDIT 4 */|

# make_preferred, to /:
/make_preferred() {$/{
n
s|^#  if .*|#  if 1 /* ZDOS_EDIT 5 */|
n
s|L'/', L'\\\\'|'\\\\', '/'|
}

# root_path:
/path root_path() const {$/{
n
s|^#  if .*|#  if 1 /* ZDOS_EDIT 6 */|
}

# generic_string and the others, with /:
s|std::string generic_string() const { return __pn_; }|std::string generic_string() const { return path(*this).make_preferred().__pn_; } /* ZDOS_EDIT 7 */|
/generic_u8string() const {/{
s|std::u8string(__pn_.begin(), __pn_.end())|path(*this).make_preferred().u8string()|
s|return __pn_;|return path(*this).make_preferred().__pn_;|
}
/generic_[wu1362]*string() const { return string</s|return string<|return path(*this).make_preferred().string<|
/^  generic_string(const _Allocator/{
n
s|return string<|return path(*this).make_preferred().string<|
}

# /D: is D:'s root:
s|^    return has_root_directory();|    return has_root_directory() \|\| (__pn_.size() == 3 \&\& has_root_name() \&\& __pn_[2] == ':'); /* ZDOS_EDIT 8 */|

# The separator of a path's next part:
s|^  // private helper to allow reserving memory in the path|  // D:\\X goes on with \\, others with /\
  _LIBCPP_HIDE_FROM_ABI static value_type __zdos_separator(__string_view __s) {\
    return __s.find('\\\\') != __string_view::npos \&\& __s.find('/') == __string_view::npos ? '\\\\' : '/';\
  } /* ZDOS_EDIT 9 */\
\
&|
