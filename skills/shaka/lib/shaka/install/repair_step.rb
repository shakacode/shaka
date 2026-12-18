# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'shellwords'
require_relative 'locations'

module Shaka
  module Install
    # Runs one next command from install --status without a shell. A PowerShell user's PATH has no sh, ln,
    # mv, or date, and Windows cannot start bin/install from its first line. Status quotes every word with
    # Shellwords, so splitting recovers the words. Git runs as printed, the installer runs under this Ruby,
    # and the link and the rename happen here. Any other command is refused, not run.
    class RepairStep
      STAMP = Locations::RETIRED_STAMP

      def initialize(command, environment)
        @command = command
        @environment = environment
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
        in [installer, *] if installer.end_with?('/bin/install') then capture([RbConfig.ruby, *words])
        else ["Repair cannot run this command; run it yourself: #{Shellwords.join(words)}\n", false]
        end
      rescue SystemCallError => e
        ["#{e.message}\n", false]
      end

      def capture(words)
        output, process = Open3.capture2e(@environment, *words)
        [output, process.success?]
      end

      # Only a link is replaced, so a folder or file at the path stops the step.
      def relink(target, link)
        File.unlink(link) if File.symlink?(link)
        File.symlink(target, link)
        ['', true]
      end

      # Never over an existing file, as mv -n.
      def rename(from, to)
        File.rename(from, to) unless File.exist?(to) || File.symlink?(to)
        ['', true]
      end
    end
  end
end
