# frozen_string_literal: true

module Obentou
  class Terminal
    # Inline images: sixel (DCS q), kitty (APC G) and iTerm2 (OSC 1337).
    module GraphicsProtocols
      PAYLOAD_LIMIT = 256 * 1024 * 1024
      # The most bytes for all keys of a command.
      CONTROL_LIMIT = 4096
      PLACEMENT_LIMIT = 512 * 1024 * 1024
      PLACEMENT_COUNT_LIMIT = Screen::PLACEMENT_COUNT_LIMIT
      # The most columns or rows that a program can ask an image to cover.
      MAX_CELLS = 1000
      # What a program can delete only from the screen, and not from the history.
      SCREEN_TARGETS = %w[a c p q y].freeze

      def apc(body)
        return unless body.start_with?("G") && (body.byteindex(";") || body.bytesize) <= CONTROL_LIMIT

        command = join_chunks(Graphics::KittyCommand.parse(body)) or return
        run_kitty(command)
      end

      # Shows an image at the cursor. Sizes are in pixels. The covered size is
      # that of the image and the space before it, and decides about the cells.
      def place_image(image, width: image.width, height: image.height, covered_width: width, covered_height: height,
                      offset_x: 0, offset_y: 0, move: :after, **)
        @tail = nil # Text after an image does not continue the text before it.
        @screen.complete_wrap(@style) unless move == :stay
        placement = Graphics::Placement.new(
          image:, row: @screen.base + @screen.y, col: @screen.x,
          cols: count_cells(covered_width, @cell_width), rows: count_cells(covered_height, @cell_height),
          width: width.fdiv(@cell_width), height: height.fdiv(@cell_height),
          offset_x:, offset_y:, inset_x: offset_x.fdiv(@cell_width), inset_y: offset_y.fdiv(@cell_height), **
        )
        return place_like_text(placement, move) if placement.erasable && move != :stay

        add_placement(placement)
        move_past(placement, move)
        placement
      end

      # The images on the visible rows: those that are placed there, and those that
      # placeholders in the text stand for. This runs for every frame.
      def shown_placements
        placed = @screen.visible_placements
        return placed if @images.virtual.empty?

        @placeholder_reader ||= Graphics::PlaceholderReader.new(@images.virtual)
        placed + @placeholder_reader.placements(@screen.visible_lines, @screen.viewport_top, @cell_width, @cell_height)
      end

      private

      # Rounding errors of the length must not add another cell.
      def count_cells(length, cell) = [(length.fdiv(cell) - Graphics::SMALLEST_PIECE).ceil, 1].max

      # The rows of an erasable image scroll as rows of text would. It is added
      # after the line feeds, where it belongs then.
      def place_like_text(placement, move)
        start = @screen.y
        # No line feed scrolls below the region or beside its side margins.
        scrolls = start <= @screen.bottom && @screen.x.between?(@screen.left, @screen.right)
        move_past(placement, move)
        scrolled = scrolls ? placement.rows - 1 - (@screen.y - start) : 0
        parts_after_scrolling(placement, scrolled).each { |part| add_placement(part) }
        placement
      end

      # The rows that leave a region are lost, unless they go to the history.
      def parts_after_scrolling(placement, count)
        last = @screen.base + @screen.rows - 1
        return [placement.part_on(placement.row, last)].compact if count.zero? || @screen.scrolls_into_history?

        margin = @screen.base + @screen.top
        above = placement.part_on(placement.row, margin - 1)
        placement.row -= count
        [above, placement.part_on(margin, last)].compact
      end

      def add_placement(placement)
        placements = @screen.placements
        remove_replaced(placements, placement)
        placements << placement
        placements.shift if placements.size > PLACEMENT_COUNT_LIMIT
        limit_placement_size(placements)
      end

      # There can be a thousand others, and most are in the history: without an id
      # to look for, those above the new one only need one comparison.
      def remove_replaced(placements, new)
        if new.image.id && new.id.positive?
          placements.reject! { |other| (other.id == new.id || new.erasable) && replaces?(new, other) }
        else
          row = new.row
          placements.reject! { |other| other.row >= row && replaces?(new, other) }
        end
      end

      # Placements of the same image share its pixels, so it counts only once.
      # That takes longer to find out than whether it matters.
      def limit_placement_size(placements)
        return if placements.sum { |placement| placement.image.bytesize } <= PLACEMENT_LIMIT

        uses = placements.map(&:image).tally
        size = uses.each_key.sum(&:bytesize)
        while placements.size > 1 && size > PLACEMENT_LIMIT
          image = placements.shift.image
          uses[image] -= 1
          size -= image.bytesize if uses[image].zero?
        end
      end

      # A program that plays a video draws every picture in the same place.
      # Parts of erased images must not pile up under it. But a program can
      # delete an image with an id, and then sees again what was under it.
      def replaces?(new, old)
        return true if new.erasable && old.erasable && new.encloses?(old)
        return false unless old.image.id == new.image.id
        return old.id == new.id if new.image.id && new.id.positive?
        return false if new.image.id && old.source != new.source

        old.row == new.row && old.col == new.col && old.cols == new.cols && old.rows == new.rows &&
          old.id.zero? && old.z == new.z
      end

      def move_past(placement, move)
        return if move == :stay

        @screen.linefeeds(placement.rows - 1)
        move == :after ? @screen.move_after(placement.col + placement.cols) : @screen.move_to(placement.col, @screen.y)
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
        place_image(image, move: :below, erasable: true) if image
      rescue Graphics::DecodeError
        nil # There is no way to report it to the program.
      end

      # -- iTerm2 ----------------------------------------------------------

      ItermFile = Struct.new(:options, :data)

      def iterm_command(text)
        name, value = text.split("=", 2)
        case name
        when "File"
          options, data = value.to_s.split(":", 2)
          show_iterm_file(iterm_options(options), data) if data
        when "MultipartFile" then @iterm_file = ItermFile.new(iterm_options(value), "".b)
        when "FilePart" then add_iterm_part(value.to_s)
        when "FileEnd" then finish_iterm_file
        end
      end

      def iterm_options(text)
        text.to_s.split(";").to_h do |pair|
          name, value = pair.split("=", 2)
          [name, value.to_s]
        end
      end

      def add_iterm_part(text)
        return unless @iterm_file

        @iterm_file.data << text
        @iterm_file = nil if @iterm_file.data.bytesize > PAYLOAD_LIMIT
      end

      def finish_iterm_file
        file = @iterm_file
        @iterm_file = nil
        show_iterm_file(file.options, file.data) if file
      end

      def show_iterm_file(options, data)
        return unless options["inline"] == "1"

        image = Graphics::Decoder.decode(data.unpack1("m"))
        width, height = iterm_size(image, options)
        place_image(image, width:, height:, erasable: true, move: options["doNotMoveCursor"] == "1" ? :stay : :after)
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
        return limit_size(*size) unless stretched

        [[size[0], MAX_CELLS * @cell_width].min, [size[1], MAX_CELLS * @cell_height].min]
      end

      # "auto", cells ("10"), pixels ("10px") or a part of the screen ("10%").
      def iterm_length(text, cell, cells)
        case text
        when /\A\d+\z/ then Graphics.number(text).clamp(1, MAX_CELLS) * cell
        when /\A\d+px\z/ then Graphics.number(text).clamp(1, Graphics::MAX_SIDE)
        when /\A\d+%\z/ then Graphics.number(text).clamp(1, 100) * cell * cells / 100
        end
      end

      # -- Kitty -----------------------------------------------------------

      # Returns the whole command once its last chunk is here.
      def join_chunks(command)
        @kitty_command = nil unless @kitty_command&.continued_by?(command)
        return command if @kitty_command.nil? && command.last_chunk?

        @kitty_command ? @kitty_command << command : @kitty_command = command
        too_long = @kitty_command.encoded_size > PAYLOAD_LIMIT
        return if !too_long && !command.last_chunk?

        whole = @kitty_command
        @kitty_command = nil
        whole unless too_long
      end

      def run_kitty(command)
        if command.id && command.number && command.action != "d"
          raise Graphics::KittyCommand::Failure.new("EINVAL", "Must not specify both image id and image number")
        end
        raise Graphics::KittyCommand::Failure.new("EINVAL", "ids have 32 bits") unless command.valid_ids?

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

      # The old image with the id goes even when the new one is damaged. The
      # program would show it for the new one.
      def receive_kitty_image(command)
        return command.decode_image if command.action == "q"

        id = command.id
        forget_kitty_image(id) if id
        image = command.decode_image
        @images.add(image, id:, number: command.number, shown: shown_image_ids) if id || command.number
        image
      end

      # Both screens show images of the same store.
      def forget_kitty_image(id)
        @images.delete(id)
        [@primary, @alternate].each do |screen|
          screen.placements.reject! { |placement| placement.image.id == id }
        end
      end

      def shown_image_ids
        placed = [@primary, @alternate].flat_map { |screen| screen.placements.map { |placement| placement.image.id } }
        placed.concat(@images.virtual.image_ids)
      end

      def find_kitty_image(command)
        image = command.id ? @images[command.id] : @images.find_by_number(command.number)
        image or raise Graphics::KittyCommand::Failure.new("ENOENT", "no such image")
      end

      def place_kitty_image(image, command)
        if command.positive("P")
          raise Graphics::KittyCommand::Failure.new("EINVAL", "relative placements are not supported")
        end

        id = command.positive("p") if image.id # Without an image id, it means nothing.
        source = kitty_source(image, command)
        virtual = command.integer("U") == 1
        @images.virtual.delete(image.id, id || 0) if virtual || id
        remove_placement(image, id) if virtual || source.nil?
        return unless source
        return place_virtually(image, id, source, command) if virtual

        width, height = kitty_size(source, command)
        offset_x = (command.integer("X") || 0).clamp(0, @cell_width - 1)
        offset_y = (command.integer("Y") || 0).clamp(0, @cell_height - 1)
        shown_width, shown_height = kitty_size(source, command, offset_x, offset_y)
        place_image(image, width: shown_width, height: shown_height, source:, offset_x:, offset_y:,
                           covered_width: covered_length(width, offset_x, command.positive("c"), @cell_width),
                           covered_height: covered_length(height, offset_y, command.positive("r"), @cell_height),
                           move: command.integer("C") == 1 ? :stay : :after,
                           z: command.integer("z"), id:)
      end

      # Without a given size, the box has the cells that the image needs. The text
      # is written for those, so they stay when the size of a cell changes. Without
      # an id, no text can name the image.
      def place_virtually(image, id, source, command)
        return unless image.id

        _, _, width, height = source
        cols = command.positive("c") || width.ceildiv(@cell_width)
        rows = command.positive("r") || height.ceildiv(@cell_height)
        @images.virtual.add(image, id || 0, cols: [cols, MAX_CELLS].min, rows: [rows, MAX_CELLS].min, source:)
      end

      # Something that shows nothing replaces a placement with its id too.
      def remove_placement(image, id)
        @screen.placements.reject! { |placement| id && placement.id == id && placement.image.id == image.id }
      end

      # A given number of cells includes the offset inside the first one.
      def covered_length(length, offset, cells, cell)
        cells ? length : [length + offset, MAX_CELLS * cell].min
      end

      # The part of the image to show: [x, y, width, height], or nil when it is
      # outside of the image.
      def kitty_source(image, command)
        x = command.positive("x") || 0
        y = command.positive("y") || 0
        return if x >= image.width || y >= image.height

        width = [command.positive("w") || image.width, image.width - x].min
        height = [command.positive("h") || image.height, image.height - y].min
        [x, y, width, height]
      end

      # An offset takes its pixels from the given cells.
      def kitty_size(source, command, offset_x = 0, offset_y = 0)
        _, _, width, height = source
        columns = command.positive("c")&.clamp(1, MAX_CELLS)
        rows = command.positive("r")&.clamp(1, MAX_CELLS)
        target_width = columns && ((columns * @cell_width) - offset_x)
        target_height = rows && ((rows * @cell_height) - offset_y)
        target_width ||= target_height ? width * target_height.fdiv(height) : width
        target_height ||= columns ? height * target_width.fdiv(width) : height
        limit_size(target_width, target_height)
      end

      # A lower case target removes placements, an upper case one also the data.
      # Erasable images belong to the text, and only text replaces them.
      def delete_kitty_images(command)
        target = command["d"] || "a"
        kind = target.downcase
        ids = remove_kitty_placements(kind, command).map { |placement| placement.image.id }
        ids.concat(remove_virtual_placements(kind, command))
        return if target == kind

        # With a placement id, only the placement was meant.
        ids << command.id if target == "I" && !command.positive("p")
        ids << @images.find_by_number(command.number)&.id if target == "N" && !command.positive("p")
        ids.concat(@images.ids_between(*id_range(command))) if target == "R"
        (ids.compact.uniq - shown_image_ids).each { |id| @images.delete(id) }
      end

      # Most of a thousand images can be in the history, and SCREEN_TARGETS are not:
      # that is quicker to see. Returns the removed ones.
      def remove_kitty_placements(target, command)
        first_row = SCREEN_TARGETS.include?(target) ? @screen.base : -Float::INFINITY
        selected = []
        @screen.placements.reject! do |placement|
          next if placement.erasable || placement.row + placement.rows <= first_row

          selected << placement if kitty_target?(placement, target, command)
        end
        selected
      end

      # Virtual placements are nowhere on the screen, so only the targets that name an
      # image reach them. Returns the ids of the images that had one.
      def remove_virtual_placements(target, command)
        virtual = @images.virtual
        case target
        when "i", "n"
          image_id = target == "i" ? command.id : @images.find_by_number(command.number)&.id
          id = command.positive("p")
          [image_id].select { id ? virtual.delete(image_id, id) : virtual.delete_all(image_id) }
        when "r"
          virtual.image_ids.grep(Range.new(*id_range(command))).each { |image_id| virtual.delete_all(image_id) }
        else []
        end
      end

      def kitty_target?(placement, target, command)
        case target
        when "a" then placement.last_row >= @screen.base
        when "i" then named?(placement, command.id, command)
        when "n" then named?(placement, @images.find_by_number(command.number)&.id, command)
        when "r" then placement.image.id&.between?(*id_range(command))
        when "c" then covers_cell?(placement, @screen.x, @screen.y)
        when "p" then covers_cell?(placement, coordinate(command, "x"), coordinate(command, "y"))
        when "q"
          placement.z == command.integer("z").to_i && kitty_target?(placement, "p", command)
        when "x" then covers_column?(placement, coordinate(command, "x"))
        when "y" then covers_row?(placement, coordinate(command, "y"))
        when "z" then placement.z == command.integer("z").to_i
        end
      end

      def id_range(command) = [command.integer("x").to_i, command.integer("y").to_i]

      # Counted from 0, or nil when it names no cell: the row before the first one
      # is in the history.
      def coordinate(command, key) = command.positive(key)&.pred

      def named?(placement, image_id, command)
        placement_id = command.positive("p")
        image_id && placement.image.id == image_id && (placement_id.nil? || placement.id == placement_id)
      end

      def covers_cell?(placement, x, y) = covers_column?(placement, x) && covers_row?(placement, y)
      def covers_column?(placement, x) = x&.between?(placement.col, placement.col + placement.cols - 1)
      def covers_row?(placement, y) = y && (@screen.base + y).between?(placement.row, placement.last_row)
    end
  end
end
