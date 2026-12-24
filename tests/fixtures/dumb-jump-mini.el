;; Minimal fixture used by tests for the dumb-jump.el extractor.

(defcustom dumb-jump-find-rules
  '( (:language "c++" :type "function"
      :supports ("ag" "rg")
      :regex "\\bJJJ\\s*\\("
      :tests ("int test(" "void test (")
      :not ("int testX(" "int other("))
    (:language "elisp" :type "function"
      :supports ("ag" "grep")
      :regex "\\(defun\\s+JJJ\\j"
      :tests ("(defun test ")
      :not ("(defun tester"))
    (:language "python" :type "variable"
      :supports ("rg")
      :regex "^\\s*JJJ\\s*=.*\\j"
      :tests ("test = 1")
      :not ("test == 1")))
  "List of regex patttern templates used by dumb-jump."
  :group 'dumb-jump)

(defcustom dumb-jump-language-file-exts
  '((:language "c++"    :ext "cpp" :agtype "cpp" :rgtype "cpp")
    (:language "c++"    :ext "h"   :agtype "c"   :rgtype "c")
    (:language "python" :ext "py"  :agtype "python" :rgtype "py")
    (:language "shell"  :ext "sh"  :agtype nil   :rgtype nil))
  "File extensions per language.")

(defcustom dumb-jump-language-comments
  '((:comment "//" :language "c++")
    (:comment "/*" :language "c++")
    (:comment "#"  :language "python")
    (:comment "#"  :language "shell"))
  "Comment prefixes per language.")

(defcustom dumb-jump-language-aliases-alist
  '(("sh" . "shell")
    ("arduino" . "c++"))
  "Aliases.")
