class GitWax < Formula
  desc "Git workflow tools, mostly LLM-powered"
  homepage "https://github.com/Waxmard/git-wax"
  url "https://github.com/Waxmard/git-wax/archive/refs/tags/__TAG__.tar.gz"
  sha256 "__SHA256__"
  license "MIT"

  depends_on "python3"

  def install
    libexec.install "bin", "lib"
    (libexec/"python/git_wax").install Dir["python/git_wax/*.{py,txt,conf}"], "python/git_wax/prompts"
    bin.install_symlink libexec/"bin/git-wax"
  end

  test do
    assert_match "anthropic-api", shell_output("#{bin}/git-wax providers")
  end
end
