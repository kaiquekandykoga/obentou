# frozen_string_literal: true

require "test_helper"

# Compares random operations between margins, and on rectangles, with a naive
# model, which knows nothing but cells.
class TerminalMarginsModelTest < Test::Unit::TestCase
  # A cell is nil or [character, half, number of the character].
  class Model
    attr_reader :x, :y

    def initialize(cols, rows)
      @cols = cols
      @rows = rows
      @grid = Array.new(rows) { Array.new(cols) }
      @x = @y = @count = 0
      @pending = @insert = @origin = false
      region(0, rows - 1)
      margins(0, cols - 1)
    end

    def text = @grid.map { |row| row.map { |char, half| half == 1 ? "" : char || " " }.join }

    # The half of a wide character without the other one becomes a blank.
    def drop_halves
      @grid.each do |row|
        row.each_with_index do |(_, half, id), x|
          next if half.nil?

          other = half.zero? ? row[x + 1] : (row[x - 1] if x.positive?)
          row[x] = nil unless other && other[1] == 1 - half && other[2] == id
        end
      end
    end

    def region(top, bottom)
      @top = top
      @bottom = bottom
      go(0, 0)
    end

    def margins(left, right)
      @left = left
      @right = right
      go(0, 0)
    end

    def insert(enabled) = @insert = enabled

    def origin(enabled)
      @origin = enabled
      go(0, 0)
    end

    def go(x, y)
      @x = @origin ? (x + @left).clamp(@left, @right) : x.clamp(0, @cols - 1)
      @y = @origin ? (y + @top).clamp(@top, @bottom) : y.clamp(0, @rows - 1)
      @pending = false
    end

    def put(char, width)
      wrap if @pending || @x + width > stop
      insert_cells(width) if @insert && inside?
      id = @count += 1
      width.times { |half| @grid[@y][@x + half] = [char, width == 1 ? nil : half, id] }
      drop_halves
      edge = stop
      @x += width
      return if @x < edge

      @x = edge - 1
      @pending = true
    end

    def stop = @x > @right ? @cols : @right + 1
    def inside? = @x.between?(@left, @right)

    def wrap
      index
      @x = @left
    end

    def index
      @pending = false
      if @y == @bottom then scroll(@top, 1) if inside?
      elsif @y < @rows - 1 then @y += 1
      end
    end

    def reverse_index
      @pending = false
      if @y == @top then scroll(@top, -1) if inside?
      elsif @y.positive? then @y -= 1
      end
    end

    def carriage_return
      @x = @x < @left ? 0 : @left
      @pending = false
    end

    # Moves the cells between the margins up, or down.
    def scroll(from, count)
      old = @grid.map(&:dup)
      (from..@bottom).each do |y|
        source = y + count
        (@left..@right).each { |x| @grid[y][x] = source.between?(from, @bottom) ? old[source][x] : nil }
      end
      drop_halves
    end

    def change_lines(count)
      return unless inside? && @y.between?(@top, @bottom)

      scroll(@y, count)
      carriage_return
    end

    def insert_cells(count) = move_cells(-count)

    def move_cells(count)
      @pending = false
      return unless inside?

      old = @grid[@y].dup
      (@x..@right).each { |x| @grid[@y][x] = (x + count).between?(@x, @right) ? old[x + count] : nil }
      drop_halves
    end

    def erase(count)
      @pending = false
      (@x...[@x + count, @cols].min).each { |x| @grid[@y][x] = nil }
      drop_halves
    end

    def rectangle(params)
      top, left, bottom, right = params
      first_x, last_x, first_y, last_y = @origin ? [@left, @right, @top, @bottom] : [0, @cols - 1, 0, @rows - 1]
      ys = (first_y + top - 1).clamp(first_y, last_y)..(first_y + bottom - 1).clamp(first_y, last_y)
      xs = (first_x + left - 1).clamp(first_x, last_x)..(first_x + right - 1).clamp(first_x, last_x)
      [xs, ys, last_x, last_y]
    end

    def fill(char, params)
      xs, ys = rectangle(params)
      ys.each { |y| xs.each { |x| @grid[y][x] = char && [char, nil, @count += 1] } }
      drop_halves
    end

    def copy(params, to_y, to_x)
      xs, ys, last_x, last_y = rectangle(params)
      to_xs, to_ys = rectangle([to_y, to_x, to_y, to_x])
      old = @grid.map(&:dup)
      ys.each_with_index do |y, down|
        xs.each_with_index do |x, across|
          next if to_ys.begin + down > last_y || to_xs.begin + across > last_x

          char, half, = old[y][x]
          # The copy is another character than the original.
          id = [:copy, @count, y, half == 1 ? x - 1 : x]
          @grid[to_ys.begin + down][to_xs.begin + across] = char && [char, half, id]
        end
      end
      @count += 1
      drop_halves
    end
  end

  test "random operations change the same cells as in the model" do
    400.times do |seed|
      random = Random.new(seed)
      @cols = random.rand(3..14)
      @rows = random.rand(1..7)
      terminal = Obentou::Terminal.new(cols: @cols, rows: @rows)
      terminal.feed("\e[?69h")
      model = Model.new(@cols, @rows)
      80.times do
        sequence = operation(random, model)
        terminal.feed(sequence)
        message = "seed #{seed} #{sequence.dump}"
        assert_equal model.text, terminal.screen.lines.map(&:text), message
        assert_equal [model.x, model.y], [terminal.screen.x, terminal.screen.y], message
      end
    end
  end

  private

  # Does something in the model and returns the sequence for it.
  def operation(random, model)
    count = random.rand(1..4)
    case random.rand(24)
    when 0..5 then print(random, model)
    when 6, 7 then "\e[#{(y = random.rand(@rows)) + 1};#{(x = random.rand(@cols)) + 1}H".tap { model.go(x, y) }
    when 8 then "\n".tap { model.index }
    when 9 then "\eM".tap { model.reverse_index }
    when 10 then "\r".tap { model.carriage_return }
    when 11 then "\e[#{count}S".tap { model.scroll(model.instance_variable_get(:@top), count) }
    when 12 then "\e[#{count}T".tap { model.scroll(model.instance_variable_get(:@top), -count) }
    when 13 then "\e[#{count}L".tap { model.change_lines(-count) }
    when 14 then "\e[#{count}M".tap { model.change_lines(count) }
    when 15 then "\e[#{count}@".tap { model.move_cells(-count) }
    when 16 then "\e[#{count}P".tap { model.move_cells(count) }
    when 17 then "\e[#{count}X".tap { model.erase(count) }
    when 18, 19 then limit(random, model)
    when 20 then mode(random, model)
    else change_rectangle(random, model)
    end
  end

  def print(random, model)
    Array.new(random.rand(1..9)) do
      wide = random.rand(4).zero?
      char = (wide ? %w[一 二 三 弁] : [*"a".."z"]).sample(random:)
      model.put(char, wide ? 2 : 1)
      char
    end.join
  end

  def limit(random, model)
    if random.rand(2).zero?
      left, right = Array.new(2) { random.rand(@cols) }.sort
      model.margins(left, right) if left < right
      "\e[#{left + 1};#{right + 1}s"
    else
      top, bottom = Array.new(2) { random.rand(@rows) }.sort
      model.region(top, bottom) if top < bottom
      "\e[#{top + 1};#{bottom + 1}r"
    end
  end

  def mode(random, model)
    enabled = random.rand(2).zero?
    if random.rand(2).zero?
      model.insert(enabled)
      "\e[4#{enabled ? "h" : "l"}"
    else
      model.origin(enabled)
      "\e[?6#{enabled ? "h" : "l"}"
    end
  end

  def change_rectangle(random, model)
    params = [@rows, @cols, @rows, @cols].map { |size| random.rand(1..(size + 1)) }
    case random.rand(3)
    when 0 then "\e[88;#{params.join(";")}$x".tap { model.fill("X", params) }
    when 1 then "\e[#{params.join(";")}$z".tap { model.fill(nil, params) }
    else
      row = random.rand(1..@rows)
      column = random.rand(1..@cols)
      model.copy(params, row, column)
      "\e[#{params.join(";")};1;#{row};#{column};1$v"
    end
  end
end
