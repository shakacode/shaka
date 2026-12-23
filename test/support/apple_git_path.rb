# frozen_string_literal: true

require 'open3'
require 'shellwords'

# On macOS, /usr/bin/git is Apple's launcher: every call looks up the active developer tools, then
# starts the real Git from them. The suite runs Git tens of thousands of times, so test_helper puts
# those tools directly before /usr/bin on PATH. They are the programs the launchers there would start,
# and anything earlier on PATH, such as Homebrew's Git or a test's fake, still wins.
module AppleGitPath
  LAUNCHERS = '/usr/bin'

  module_function

  # Returns PATH unchanged when Git is not Apple's launcher or its tools cannot be used.
  def resolve(path, git:, tools: method(:tools))
    return path unless git == File.join(LAUNCHERS, 'git')

    found = tools.call
    return path unless found

    path.split(File::PATH_SEPARATOR, -1).flat_map { |dir| dir.chomp('/') == LAUNCHERS ? [found, dir] : [dir] }
        .join(File::PATH_SEPARATOR)
  end

  # The folder of the real Git, or nil. PATH cannot hold a folder with a colon, and some fixtures put
  # Git's path in a shell script unquoted, so a folder such as "Xcode Beta.app" keeps the launcher.
  def tools(platform: RUBY_PLATFORM, locate: method(:locate))
    return unless platform.include?('darwin')

    git = locate.call.to_s
    return if git.include?(File::PATH_SEPARATOR) || Shellwords.escape(git) != git

    File.dirname(git) if git.start_with?('/') && File.file?(git)
  end

  def locate
    output, status = Open3.capture2('/usr/bin/xcrun', '--find', 'git', err: File::NULL)
    output.strip if status.success?
  rescue SystemCallError
    nil
  end
end
