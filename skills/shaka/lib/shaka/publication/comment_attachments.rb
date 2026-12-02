# frozen_string_literal: true

module Shaka
  # Posts a comment with files attached, such as a UI check's captures.
  #
  # Workaround: GitHub's attachment upload endpoint refuses GitHub App installation tokens
  # (cli/cli#14309), so `gh --attach` cannot work for an agent acting as an App bot. Until GitHub
  # accepts those tokens, the files for one are committed to the repository under a ref outside
  # refs/heads, so no branch or pull request changes, and the body links each file at that commit.
  # GitHub renders those links for anyone who can read the repository. Once uploads accept
  # installation tokens, delete this path and let every token use `--attach`.
  module CommentAttachments
    LIMIT = 65_536 # GitHub's limit on a comment body, in characters.
    REF = 'refs/shaka/ui-checks'
    FOLDER = 'ui-check' # The committed captures' folder, which tells their links from other file links.
    IMAGE = /\.(?:png|jpe?g|gif|webp|svg)\z/i

    # gh uploads each "PATH#ALT TEXT" attachment, rewriting a body reference to the file;
    # the REST API alone cannot upload images. An installation token commits and links them instead.
    def post_comment(body, attachments: [])
      argv = %W[gh pr comment #{@number} --repo #{@repository} --body-file -]
      unless attachments.any? && installation_token?
        return capture(argv + attachments.flat_map { |attachment| ['--attach', attachment] }, input: publishable(body))
      end

      capture(argv, input: committed_body(body, attachments))
    end

    private

    # GitHub refuses this listing with 403 to every other token, so the token itself is never read.
    def installation_token?
      api('installation/repositories')
      true
    rescue Error => e
      raise unless e.http_status == 403

      false
    end

    # A commit SHA is always 40 characters, so the body is measured before anything is written.
    def committed_body(body, attachments)
      captures = attachments.each_with_index.map { |attachment, index| capture_file(attachment, index) }
      length = publishable(link_captures(body, captures, '0' * 40)).length
      if length > LIMIT
        raise Error, "The comment with its captures linked would be #{length} characters, over GitHub's " \
                     "limit of #{LIMIT}."
      end

      commit = capture_commit(captures)
      git_write { git_data('refs', ref: "#{REF}/#{@number}/#{commit}", sha: commit, key: 'ref') }
      publishable(link_captures(body, captures, commit))
    end

    # Mirrors gh's --attach: a body reference to a capture's path becomes its link, and a capture
    # the body does not reference is appended with its alt text. GitHub plays only uploaded videos
    # inline, so a recording, placed or appended, is a link to its file.
    def link_captures(body, captures, commit)
      captures.reduce(body) do |text, capture|
        url = "https://github.com/#{@repository}/blob/#{commit}/#{capture[:name]}?raw=true"
        image = capture[:path].match?(IMAGE)
        reference = "](#{capture[:path]})"
        next "#{text}\n#{'!' if image}[#{escaped(capture[:alt])}](#{url})\n" unless text.include?(reference)

        text = unmark_recording(text, reference) unless image
        text.gsub(reference, "](#{url})")
      end
    end

    # The caption may hold escaped brackets, or a balanced pair, as Markdown allows.
    def unmark_recording(text, reference)
      text.gsub(/!(\[(?:\\.|\[(?:\\.|[^\\\[\]])*\]|[^\\\[\]])*#{Regexp.escape(reference)})/, '\1')
    end

    # A label goes into Markdown as one line of text, so it can neither end the link nor hold an HTML
    # comment, such as a UI check's own markers.
    def escaped(label)
      label.gsub(/[\[\]\\]/) { |char| "\\#{char}" }.gsub('<', '&lt;').gsub(/\s*\n\s*/, ' ')
    end

    def capture_file(attachment, index)
      path, alt = attachment.split('#', 2)
      { path:, alt: alt || File.basename(path), name: "#{FOLDER}/#{index}-#{File.basename(path).gsub(/[^\w.-]/, '-')}" }
    end

    def capture_commit(captures)
      git_write do
        tree = captures.map do |capture|
          content = [File.binread(capture[:path])].pack('m0')
          { path: capture[:name], mode: '100644', type: 'blob', sha: git_data('blobs', content:, encoding: 'base64') }
        end
        git_data('commits', message: "UI captures for pull request ##{@number}", tree: git_data('trees', tree:),
                            parents: [])
      end
    end

    def git_data(kind, key: 'sha', **fields)
      api("repos/#{@repository}/git/#{kind}", method: 'POST', fields:).fetch(key)
    end

    # GitHub answers a missing permission with 403, or with 404 where it hides the repository.
    def git_write
      yield
    rescue Error => e
      raise unless [403, 404].include?(e.http_status)

      raise Error, "Committing the captures under #{REF} failed; the GitHub App needs the Contents: write " \
                   "permission on #{@repository}. #{e.message}"
    end
  end
end
