# frozen_string_literal: true

module Obentou
  class Terminal
    # Messages for the desktop (OSC 9, 777 and 99) and the progress of a program
    # (OSC 9;4).
    module Notifications
      # Characters.
      NOTIFICATION_TITLE_LIMIT = 256
      NOTIFICATION_BODY_LIMIT = 1024
      # Notifications that wait for their other parts.
      PENDING_LIMIT = 8
      ID_LIMIT = 64
      # Bytes of a part that count: enough for the longest body in Base64.
      PART_LIMIT = 8192

      # OSC 9 also has the commands of ConEmu, which begin with a number. It only
      # documents 1 to 12, so any other number is the text of a notification.
      CONEMU_COMMAND = /\A(?:[1-9]|1[0-2])(?:;|\z)/
      PROGRESS = /\A4;([0-4])(?:;(\d*))?\z/
      PROGRESS_STATES = { "1" => :normal, "2" => :error, "3" => :indeterminate, "4" => :paused }.freeze
      MAX_DIGITS = 9

      # What the answer to a kitty query lists: notifications are always shown.
      SUPPORTED = "o=always:p=title,body,?"
      # Parts that can belong to a notification, but show nothing here.
      IGNORED_PARTS = %w[icon buttons].freeze

      PendingNotification = Struct.new(:title, :body)
      private_constant :PendingNotification

      private

      def notify(title, body)
        title = clean_text(title, NOTIFICATION_TITLE_LIMIT)
        body = clean_text(body, NOTIFICATION_BODY_LIMIT)
        emit(:notification, title, body) unless title.empty? && body.empty?
      end

      def clean_text(text, limit) = text[0, limit].gsub(/\p{Cc}+/, " ").strip

      def notify_or_progress(text)
        return notify("", text) unless text.match?(CONEMU_COMMAND)

        change_progress(*Regexp.last_match.captures) if text.match(PROGRESS)
      end

      def notify_with_title(text)
        kind, title, body = text.split(";", 3)
        notify(title.to_s, body.to_s) if kind == "notify"
      end

      # -- Kitty -----------------------------------------------------------

      def notify_in_parts(text)
        keys, payload = text.split(";", 2)
        pairs = keys.to_s.byteslice(0, PART_LIMIT).scrub("").split(":")
        keys = pairs.to_h { |pair| pair.split("=", 2).values_at(0, 1) }
        id = keys["i"].to_s.delete("^a-zA-Z0-9_\\-+.")[0, ID_LIMIT]
        case part = keys["p"] || "title"
        when "?" then reply("\e]99;i=#{id.empty? ? 0 : id}:p=?;#{SUPPORTED}#{terminator}")
        when "title", "body" then add_notification_part(id, part, decode_part(payload.to_s, keys["e"]), keys["d"])
        when *IGNORED_PARTS then add_notification_part(id, "body", "".b, keys["d"])
        end
      end

      # Each part is encoded alone, but can end inside a character.
      def decode_part(payload, encoding)
        payload = payload.byteslice(0, PART_LIMIT)
        encoding == "1" ? payload.unpack1("m") : payload.b
      end

      # +done+ is "0" when more parts follow.
      def add_notification_part(id, part, bytes, done)
        pending = @notifications.delete(id) || PendingNotification.new("".b, "".b)
        room = PART_LIMIT - pending[part].bytesize
        pending[part] << bytes.byteslice(0, room)
        return notify(*pending.map { |text| text.force_encoding(Encoding::UTF_8).scrub }) unless done == "0"

        @notifications[id] = pending
        @notifications.shift if @notifications.size > PENDING_LIMIT
      end

      # -- Progress --------------------------------------------------------

      def change_progress(code, digits)
        state = PROGRESS_STATES[code] or return remove_progress

        percent = digits[0, MAX_DIGITS].to_i.clamp(0, 100) unless digits.to_s.empty?
        @progress = [state, state == :indeterminate ? nil : percent || default_percent(state)]
        emit(:progress, *@progress)
      end

      # Something that has stopped stays where it was. Without a number before, it
      # fills the bar, so that it can be seen.
      def default_percent(state) = state == :normal ? 0 : @progress&.last || 100

      def remove_progress
        return unless @progress

        @progress = nil
        emit(:progress, nil, nil)
      end
    end
  end
end
