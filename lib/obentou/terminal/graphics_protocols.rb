# frozen_string_literal: true

module Obentou
  class Terminal
    # Inline images: sixel (DCS q), kitty (APC G) and iTerm2 (OSC 1337).
    module GraphicsProtocols
      PAYLOAD_LIMIT = 256 * 1024 * 1024
      PLACEMENT_LIMIT = 512 * 1024 * 1024
      PLACEMENT_COUNT_LIMIT = 1024
      # The most columns or rows that a program can ask an image to cover.
      MAX_CELLS = 1000

      def dcs(prefix, params, intermediates, final, data)
        case prefix + intermediates + final
        when "q" then draw_sixel(params, data)
        when "$q" then reply("\eP0$r\e\\") # Setting reports are not supported.
        end
      end

      def apc(body)
        return unless body.start_with?("G")

        command = join_chunks(Graphics::KittyCommand.parse(body)) or return
        run_kitty(command)
      end

      # Shows an image at the cursor. Sizes are in pixels.
      def place_image(image, width: image.width, height: image.height, move: :after, **)
        cell_columns = width.fdiv(@cell_width)
        cell_rows = height.fdiv(@cell_height)
        placement = Graphics::Placement.new(
          image:, row: @screen.base + @screen.y, col: @screen.x, cols: cell_columns.ceil, rows: cell_rows.ceil,
          width: cell_columns, height: cell_rows, **
        )
        add_placement(placement)
        move_past(placement, move)
        placement
      end

      private

      def add_placement(placement)
        placements = @screen.placements
        placements.reject! { |other| replaces?(placement, other) }
        placements << placement
        placements.shift if placements.size > PLACEMENT_COUNT_LIMIT
        size = placements.sum { |other| other.image.bytesize }
        size -= placements.shift.image.bytesize while placements.size > 1 && size > PLACEMENT_LIMIT
      end

      # A program that plays a video draws every picture in the same place.
      def replaces?(new, old)
        return old.image.id == new.image.id && old.id == new.id if new.image.id && new.id.positive?

        old.row == new.row && old.col == new.col && old.cols == new.cols && old.rows == new.rows &&
          old.id.zero? && old.z == new.z
      end

      def move_past(placement, move)
        return if move == :stay

        x = placement.col
        (placement.rows - 1).times { @screen.linefeed }
        @screen.move_to(move == :after ? x + placement.cols : x, @screen.y)
      end

      # Shrinks a size in pixels that covers too many cells, and keeps its
      # proportions. One given side can make the other one very long.
      def limit_size(width, height)
        max_width = MAX_CELLS * @cell_width
        max_height = MAX_CELLS * @cell_height
        scale = [max_width.fdiv(width), max_height.fdiv(height)].min
        return [width, height] if scale >= 1

        # Rounding must not add another cell.
        [[width * scale, max_width].min, [height * scale, max_height].min]
      end

      # -- Sixel -----------------------------------------------------------

      def draw_sixel(params, data)
        image = Graphics::Sixel.decode(params, data)
        place_image(image, move: :below) if image
      rescue Graphics::DecodeError
        nil # There is no way to report it to the program.
      end

      # -- iTerm2 ----------------------------------------------------------

      def iterm_command(text)
        header, data = text.split(":", 2)
        return unless data && header.start_with?("File=")

        options = header.delete_prefix("File=").split(";").to_h do |pair|
          pair.split("=", 2).then do |k, v|
            [k, v.to_s]
          end
        end
        return unless options["inline"] == "1"

        image = Graphics::Decoder.decode(data.unpack1("m"))
        width, height = iterm_size(image, options)
        place_image(image, width:, height:)
      rescue Graphics::DecodeError
        nil # There is no way to report it to the program.
      end

      def iterm_size(image, options)
        width = iterm_length(options["width"], @cell_width, cols)
        height = iterm_length(options["height"], @cell_height, rows)
        scale_x = width&.fdiv(image.width)
        scale_y = height&.fdiv(image.height)
        stretched = width && height && options["preserveAspectRatio"] == "0"
        scale_x = scale_y = [scale_x, scale_y].min if scale_x && scale_y && !stretched
        scale_x ||= scale_y || [1.0, (cols * @cell_width).fdiv(image.width)].min
        scale_y ||= scale_x
        size = [[image.width * scale_x, 1].max, [image.height * scale_y, 1].max]
        stretched ? size : limit_size(*size)
      end

      # "auto", cells ("10"), pixels ("10px") or a part of the screen ("10%").
      def iterm_length(text, cell, cells)
        case text
        when /\A(\d+)\z/ then Regexp.last_match(1).to_i.clamp(1, MAX_CELLS) * cell
        when /\A(\d+)px\z/ then Regexp.last_match(1).to_i.clamp(1, Graphics::MAX_SIDE)
        when /\A(\d+)%\z/ then Regexp.last_match(1).to_i.clamp(1, 100) * cell * cells / 100
        end
      end

      # -- Kitty -----------------------------------------------------------

      # Returns the whole command once its last chunk is here.
      def join_chunks(command)
        return command if @kitty_command.nil? && command.last_chunk?

        @kitty_command ||= command.with_payload("".b)
        @kitty_command.payload << command.payload
        too_long = @kitty_command.payload.bytesize > PAYLOAD_LIMIT
        return if !too_long && !command.last_chunk?

        whole = @kitty_command
        @kitty_command = nil
        whole unless too_long
      end

      def run_kitty(command)
        image = case command.action
                when "t", "T", "q" then receive_kitty_image(command)
                when "p" then find_kitty_image(command)
                when "d" then return delete_kitty_images(command)
                else raise Graphics::KittyCommand::Failure.new("EINVAL", "unsupported action")
                end
        place_kitty_image(image, command) if %w[T p].include?(command.action)
        answer_kitty(command, "OK", id: command.id || (command.number && image.id)) if command.quiet.zero?
      rescue Graphics::KittyCommand::Failure => e
        answer_kitty(command, "#{e.code}:#{e.message}", id: command.id) if command.quiet < 2
      end

      def answer_kitty(command, message, id:)
        return unless id || command.number

        keys = { "i" => id, "I" => command.number, "p" => command.positive("p") }.compact
        reply("\e_G#{keys.map { |key, value| "#{key}=#{value}" }.join(",")};#{message}\e\\")
      end

      def receive_kitty_image(command)
        image = command.decode_image
        return image if command.action == "q"

        id = command.id
        @screen.placements.reject! { |placement| placement.image.id == id } if id
        @images.add(image, id:, number: command.number) if id || command.number
        image
      end

      def find_kitty_image(command)
        image = command.id ? @images[command.id] : @images.find_by_number(command.number)
        image or raise Graphics::KittyCommand::Failure.new("ENOENT", "no such image")
      end

      def place_kitty_image(image, command)
        source = kitty_source(image, command)
        width, height = kitty_size(source, command)
        place_image(image, width:, height:, source:, move: command.integer("C") == 1 ? :stay : :after,
                           z: command.integer("z"), id: command.positive("p"),
                           offset_x: command.integer("X"), offset_y: command.integer("Y"))
      end

      # The part of the image to show: [x, y, width, height].
      def kitty_source(image, command)
        x = (command.integer("x") || 0).clamp(0, image.width - 1)
        y = (command.integer("y") || 0).clamp(0, image.height - 1)
        width = [command.positive("w") || image.width, image.width - x].min
        height = [command.positive("h") || image.height, image.height - y].min
        [x, y, width, height]
      end

      def kitty_size(source, command)
        _, _, width, height = source
        columns = command.positive("c")&.clamp(1, MAX_CELLS)
        rows = command.positive("r")&.clamp(1, MAX_CELLS)
        target_width = columns && (columns * @cell_width)
        target_height = rows && (rows * @cell_height)
        target_width ||= target_height ? width * target_height.fdiv(height) : width
        target_height ||= columns ? height * target_width.fdiv(width) : height
        limit_size(target_width, target_height)
      end

      # A lower case target removes placements, an upper case one also the data.
      def delete_kitty_images(command)
        target = command["d"] || "a"
        selected, others = @screen.placements.partition do |placement|
          kitty_target?(placement, target.downcase, command)
        end
        @screen.placements.replace(others)
        return if target == target.downcase

        ids = selected.map { |placement| placement.image.id }
        ids << command.id if target == "I"
        ids << @images.find_by_number(command.number)&.id if target == "N"
        (ids.compact.uniq - others.map { |placement| placement.image.id }).each { |id| @images.delete(id) }
      end

      def kitty_target?(placement, target, command)
        case target
        when "a" then placement.last_row >= @screen.base
        when "i" then command.id && placement.image.id == command.id && matches_placement_id?(placement, command)
        when "n"
          image = @images.find_by_number(command.number)
          image && placement.image.equal?(image) && matches_placement_id?(placement, command)
        when "c" then covers_cell?(placement, @screen.x, @screen.y)
        when "p" then covers_cell?(placement, command.integer("x").to_i - 1, command.integer("y").to_i - 1)
        when "x" then covers_column?(placement, command.integer("x").to_i - 1)
        when "y" then covers_row?(placement, command.integer("y").to_i - 1)
        when "z" then placement.z == command.integer("z").to_i
        end
      end

      def matches_placement_id?(placement, command)
        id = command.positive("p")
        id.nil? || placement.id == id
      end

      def covers_cell?(placement, x, y) = covers_column?(placement, x) && covers_row?(placement, y)
      def covers_column?(placement, x) = x.between?(placement.col, placement.col + placement.cols - 1)
      def covers_row?(placement, y) = (@screen.base + y).between?(placement.row, placement.last_row)
    end
  end
end
