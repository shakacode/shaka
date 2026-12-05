# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'rbconfig'
require 'shellwords'
require_relative 'error'
require_relative 'install/antigravity_plugin'

module Shaka
  # Finishes setup for a skill copied without the installer, such as by `npx skills add`. Setup
  # records the Ruby that ran it beside SKILL.md, so the launcher stops using whatever Ruby a
  # project puts on PATH. The copying tool owns updates; an update that replaces the folder
  # drops the record, and the next run sets the copy up again.
  module CopySetup
    SKILL = File.expand_path('../..', __dir__)
    RECORD = '.shaka-ruby'
    USAGE = 'Usage: shaka setup (finishes setup for a skill copied without the installer)'
    UPDATE = 'Update it with the tool that copied it, such as `npx skills update shaka -g`; ' \
             'Shaka sets it up again on its next run.'

    module_function

    def run(arguments, skill: SKILL, ruby: RbConfig.ruby, directory: Dir.pwd)
      return puts(USAGE) || 0 if arguments == ['--help']
      raise Error, USAGE unless arguments.empty?

      # Later projects run the recorded path, so it must not depend on a link inside this one.
      ruby = File.realpath(ruby)
      refusal(File.realpath(skill), directory, ruby)&.then { |text| raise Error, text }

      record(skill, ruby)
      puts JSON.generate('status' => 'ready', 'skill' => skill, 'ruby' => ruby, 'guidance' => UPDATE)
      0
    rescue Error, SystemCallError => e
      warn "shaka: #{e.message}"
      1
    end

    # A host sandbox may protect the skill folder; the user can still run setup in a terminal.
    def record(skill, ruby)
      write(File.join(skill, RECORD), "#{ruby}\n")
    rescue SystemCallError => e
      raise Error, "Could not save Shaka's Ruby beside #{skill}/SKILL.md (#{e.message}). Run `#{command(skill)}` " \
                   'in your own terminal, then start the task again.'
    end

    # The launcher stops when the recorded Ruby is gone, so a record naming one is not setup.
    def set_up?(skill = SKILL)
      record = File.join(skill, RECORD)
      ruby = File.file?(record) && File.read(record).strip
      ruby && File.file?(ruby) && File.executable?(ruby) && copy?(skill)
    end

    # A copy is not installed by Shaka's installer or Antigravity, nor part of a Shaka source checkout.
    def copy?(skill = SKILL)
      package = File.expand_path('../..', File.realpath(skill))
      !installer_managed?(package) && !source_checkout?(package) && !Install::AntigravityPlugin.canonical_root?(package)
    rescue SystemCallError
      false
    end

    # The copy and its recorded Ruby both run in every later project, so neither may belong to this one.
    def refusal(real, directory, ruby)
      return 'This Shaka was not copied by a skills tool, so it needs no setup.' unless copy?(real)

      checkout = git_checkout(File.realpath(directory))
      return unless checkout

      if real == checkout || real.start_with?("#{checkout}/")
        "This Shaka copy is inside #{checkout}, the Git checkout you are working in, where its files could " \
          'replace the helper. Install it for your user instead: `npx skills add shakacode/shaka --skill shaka -g`.'
      elsif ruby == checkout || ruby.start_with?("#{checkout}/")
        "The Ruby running setup, #{ruby}, is inside #{checkout}, the Git checkout you are working in. " \
          'Run setup with a Ruby 3.4 installed for your user, or set SHAKA_RUBY to one.'
      end
    end

    def installer_managed?(package)
      ['.shaka-install.json', '.git/shaka-install.json'].any? { |path| File.exist?(File.join(package, path)) }
    end

    def source_checkout?(package)
      installer = File.join(package, 'bin', 'install')
      File.file?(installer) && File.read(installer).include?('skills/shaka/lib/shaka')
    end

    def git_checkout(directory)
      loop do
        return directory if File.exist?(File.join(directory, '.git'))

        parent = File.dirname(directory)
        return if parent == directory

        directory = parent
      end
    end

    def write(path, text)
      temporary = "#{path}.#{Process.pid}.tmp"
      File.write(temporary, text, perm: 0o644)
      File.rename(temporary, path)
    ensure
      FileUtils.rm_f(temporary) if temporary && File.exist?(temporary)
    end

    # What update-check says about a copy; nil for a clone without an installation record.
    def update_answer(kind)
      return { 'status' => 'custom', 'guidance' => "Copied skill. #{UPDATE}", 'reason' => 'copy' } if kind == 'copy'

      { 'status' => 'uninstalled', 'guidance' => unfinished, 'reason' => 'setup_needed' } if copy?
    end

    def unfinished = "This copy has not finished setup. Run `#{command}`, then continue the task."

    def command(skill = SKILL) = "#{Shellwords.escape(File.join(skill, 'scripts', 'shaka'))} setup"
  end
end
