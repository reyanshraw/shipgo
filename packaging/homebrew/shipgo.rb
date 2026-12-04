# Copy into your tap (e.g. reyanshraw/homebrew-tap/Formula/shipgo.rb); update url + sha256 per release.
class Shipgo < Formula
  desc "Safe, scriptable Git workflow CLI: secret scan, smart commits, releases, recovery"
  homepage "https://github.com/reyanshraw/shipgo"
  url "https://github.com/reyanshraw/shipgo/archive/refs/tags/v1.1.0.tar.gz"
  sha256 "REPLACE_WITH_SHA256_OF_TARBALL"
  license "MIT"

  depends_on "git"

  def install
    bin.install "shipgo.sh" => "shipgo"
    bash_completion.install "shipgo-completion.bash" => "shipgo"
    man1.install "man/shipgo.1"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/shipgo version")
  end
end
