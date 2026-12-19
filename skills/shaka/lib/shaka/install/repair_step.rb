# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'shellwords'
require_relative '../executable_file'
require_relative 'checkout_git'
require_relative 'locations'

module Shaka
  module Install
    # Runs one next command from install --status without a shell. A PowerShell user's PATH has no sh, ln,
    # mv, or date, and Windows cannot start bin/install from its first line. Status quotes every word with
    # Shellwords, so splitting recovers the words. Git runs as printed, the installer runs under this Ruby,
    # and the link and the rename happen here. Any other command is refused, not run.
    class RepairStep
      STAMP = Locations::RETIRED_STAMP
      # Git variables such as GIT_DIR, or a config file that sets core.worktree, would point the step's
      # git -C at another repository; status reads without them, so the step runs without them too. Only
      # the SSH and password-prompt settings a fetch needs stay.
      KEPT_GIT = CheckoutGit::AUTHENTICATION_ENV.grep_v(/\AGIT_CONFIG/).freeze
      # The installer starts as the helper does, so a project's RUBYOPT and gems stay out of it.
      RUBY = [RbConfig.ruby, '--disable-gems', '--disable-rubyopt'].freeze

      # Windows reads a variable's name in any case, so git_dir is cleared as GIT_DIR is.
      def self.environment(names = ENV.keys)
        names.grep(/\AGIT_/i).reject { |name| KEPT_GIT.include?(name.upcase) }.to_h { |name| [name, nil] }
      end

      def initialize(command, environment = self.class.environment, windows: ExecutableFile.windows?)
        @command = command
        @environment = environment
        @windows = windows
      end

      # The output, and whether every command succeeded. A failure stops the commands after it, as && does.
      def call
        output = +''
        success = @command.split(' && ').all? do |part|
          text, passed = run(Shellwords.split(part.sub(STAMP) { Time.now.utc.strftime('%Y%m%dT%H%M%SZ') }))
          output << text
          passed
        end
        [output, success]
      end

      private

      def run(words)
        case words
        in ['git', _, *] then capture(words)
        in ['ln', '-sfn', target, link] then relink(target, link)
        in ['mv', '-n', from, to] then rename(from, to)
        in [installer, *] if installer.end_with?('/bin/install') then install(words)
        else ["Repair cannot run this command; run it yourself: #{Shellwords.join(words)}\n", false]
        end
      rescue SystemCallError => e
        ["#{e.message}\n", false]
      end

      # A shell refuses an installer whose execute permission was cleared, so this does too.
      def install(words)
        return capture([*RUBY, *words]) if ExecutableFile.mode_bit_or_shebang?(words.first)

        ["Repair cannot run #{words.first}: it is not an executable file\n", false]
      end

      def capture(words)
        output, process = Open3.capture2e(@environment, *words)
        [output, process.success?]
      end

      # The new link exists before the old one goes, so a link this process may not create leaves the old
      # one in place. Only a link is replaced: a folder or file at the path stops the step. A link already
      # at the staging path is someone else's, so it stops the step too and stays.
      def relink(target, link)
        raise Errno::EEXIST, link if File.exist?(link) && !File.symlink?(link)

        staged = "#{link}.shaka-repair-#{Process.pid}"
        File.symlink(target, staged)
        begin
          replace(staged, link)
        ensure
          File.unlink(staged) if File.symlink?(staged)
        end
        ['', true]
      end

      def replace(staged, link)
        File.rename(staged, link)
      rescue SystemCallError
        raise unless @windows && File.symlink?(link)

        swap(staged, link)
      end

      # Windows refuses a rename over a link to a folder, so there the old link goes first, and comes back
      # when the rename still fails.
      def swap(staged, link)
        old = File.readlink(link)
        File.unlink(link)
        File.rename(staged, link)
      rescue SystemCallError
        File.symlink(old, link) if old && !File.symlink?(link) && !File.exist?(link)
        raise
      end

      # Never over an existing file, as mv -n: creating the name claims it, and fails when it is taken.
      def rename(from, to)
        File.write(to, '', mode: 'wx')
        begin
          File.rename(from, to)
        rescue SystemCallError
          File.unlink(to)
          raise
        end
        ['', true]
      end
    end
  end
end
