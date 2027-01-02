# frozen_string_literal: true

module Eikogram
  module Cgm
    module ClearText
      # Decodes the parameter tokens of one clear-text element into the
      # canonical binary parameter octets of that element, carrying out the
      # precision switches of ISO/IEC 8632-1 as the parser walks the stream.
      # The decoding mirrors the binary parameter types of the standard, and
      # returns the state transition that the element carries out after its
      # parameters decode.
      # rubocop:disable-next Metrics/ClassLength
      class ElementParser
        def initialize(raw, spec, cursor, state)
          @raw = raw
          @spec = spec
          @cursor = cursor
          @state = state
          @out = +"".b
        end

        # Return the octets, state transition and any typed parameters that
        # the binary octets alone cannot represent.
        def parse
          effect = parse_parameters
          effect = [:reset_picture] if begin_picture?
          [@out, effect, @parameters]
        end

        private

        def begin_picture?
          @raw.element_class.zero? && @raw.identifier == 3
        end

        # The dispatch over the parameter layouts that the inventory defines.
        # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
        def parse_parameters
          case @spec.kind
          when :empty then nil
          when :string then parse_string_parameter
          when :application_structure, :application_structure_attribute
            parse_aps_parameters
          when :version then parse_version_parameter
          when :precision then parse_precision_parameter
          when :real_precision then parse_real_precision_parameter
          when :vdc_type then parse_vdc_type_parameter
          when :enum then parse_enum_parameter
          when :coding_announcer then parse_coding_announcer_parameter
          when :scaling_mode then parse_scaling_mode_parameter
          when :colour then parse_colour_parameter
          when :colour_index then parse_colour_index_parameter
          when :index then parse_index_parameter
          when :real then parse_real_parameter
          when :vdc then parse_vdc_parameter
          when :line_size, :edge_size, :marker_size
            parse_size_parameter
          when :point_list then parse_point_list_parameter
          when :polygon_set then parse_polygon_set(@raw.incremental)
          when :extent then parse_extent_parameter
          when :circle then parse_circle_parameter
          when :ellipse then parse_ellipse_parameter
          when :text then parse_text_parameter
          when :restricted_text then parse_restricted_text_parameter
          when :font_list then parse_string_list("font name")
          when :raw then parse_raw_parameter
          end
        end

        # -- simple parameter layouts ----------------------------------------

        def parse_string_parameter
          bytes, = @cursor.string("string")
          Numbers.push_string(@out, bytes)
          nil
        end

        # BEGAPS carries an id and type, APSATTR a type and opaque record.
        # The inheritance enum has a fixed width even after INTEGERPREC.
        def parse_aps_parameters
          2.times { parse_string_parameter }
          return if @spec.kind == :application_structure_attribute

          value, offset = @cursor.enum_from_table(
            Names::APS_INHERITANCE, "APS inheritance", preserve_numeric: true
          )
          Numbers.push_signed(@out, value, 16, offset, "APS inheritance")
          nil
        end

        def parse_version_parameter
          value, offset = @cursor.int("version")
          Numbers.push_signed(@out, value, @state.integer_bits, offset,
                              "version")
          nil
        end

        def parse_precision_parameter
          value, offset = @cursor.int("precision")
          bits = precision_width(value)
          if bits.nil?
            raise ClearTextError.build(:unsupported_precision, offset,
                                       value: value)
          end
          Numbers.push_signed(@out, bits, @state.integer_bits, offset,
                              "precision")
          # The binary precision stores only the whole-octet width. Retain
          # the component maximum when it cannot be recovered from that width.
          if @spec.apply == :colour_precision && value != bits &&
              value != (1 << bits) - 1
            @parameters = Parameters::ColourRange.new(bits, value)
          end
          [@spec.apply, bits]
        end

        def precision_width(value)
          case @spec.apply
          when :colour_precision, :colour_index_precision
            # A supported explicit width is the serializer's legacy syntax.
            Numbers.precision_bits(value) || Numbers.colour_range_bits(value)
          else
            return Numbers.precision_bits(value) if @cursor.empty?

            maximum, = @cursor.int("maximum")
            Numbers.signed_range_bits(value, maximum)
          end
        end

        def parse_real_precision_parameter
          offset = @cursor.offset
          precision = if @cursor.peek&.kind == :number
                        numeric_real_precision
                      else
                        named_real_precision
                      end
          push_real_precision(precision, offset)
          real_precision_effect(precision)
        end

        def named_real_precision
          token = @cursor.next_token("real precision form")
          unless token.kind == :word
            @cursor.wrong(token.offset, "expected FIXED or FLOATING")
          end
          form = real_form_word(token)
          first, offset = @cursor.int("real precision width")
          second, = @cursor.int("real precision width")
          Numbers.real_form_from_parts(form, first, second) ||
            invalid_real_precision(offset)
        end

        def numeric_real_precision
          # Preserve explicit numeric form/width triples when they describe
          # a supported binary layout. Other numbers specify a decimal range.
          minimum, offset = @cursor.real("minimum real", preserve_integer: true)
          maximum, = @cursor.real("maximum real", preserve_integer: true)
          digits, = @cursor.int("decimal digits")
          if minimum.is_a?(Integer) && maximum.is_a?(Integer)
            explicit = Numbers.real_form_from_parts(minimum, maximum, digits)
            return explicit if explicit
          end

          Numbers.real_range_precision(minimum, maximum, digits) ||
            invalid_real_precision(offset)
        end

        def real_form_word(token)
          case token.value
          when "FIXED" then 0
          when "FLOATING" then 1
          else
            raise ClearTextError.build(
              :unknown_enum_value, token.offset,
              vocabulary: "real precision form", value: token.value
            )
          end
        end

        def invalid_real_precision(offset)
          raise ClearTextError.build(
            :value_out_of_range, offset,
            detail: "invalid real precision"
          )
        end

        def push_real_precision(precision, offset)
          form, first, second = Numbers.real_form_parts(precision)
          Numbers.push_signed(@out, form, @state.integer_bits, offset, "form")
          Numbers.push_signed(@out, first, @state.integer_bits, offset, "width")
          Numbers.push_signed(@out, second, @state.integer_bits, offset,
                              "width")
        end

        def real_precision_effect(precision)
          if [@raw.element_class, @raw.identifier] == [1, 5]
            [:real_precision, precision]
          else
            [:vdc_real_precision, precision]
          end
        end

        def parse_vdc_type_parameter
          value, offset = @cursor.enum_value(:vdc_types)
          Numbers.push_signed(@out, value, @state.integer_bits, offset,
                              "VDC type")
          [:vdc_type, value]
        end

        def parse_enum_parameter
          preserve = Names.preserve_numeric_enum?(@spec, @raw.element_class,
                                                  @raw.identifier)
          value, offset = @cursor.enum_value(
            @spec.vocabulary, preserve_numeric: preserve
          )
          Numbers.push_signed(@out, value, @state.integer_bits, offset,
                              "enumerated value")
          enum_effect(value)
        end

        def enum_effect(value)
          key = [@raw.element_class, @raw.identifier]
          effects = {
            [2, 2] => :colour_selection_mode,
            [2, 3] => :line_width_spec_mode,
            [2, 4] => :marker_size_spec_mode,
            [2, 5] => :edge_width_spec_mode,
          }
          kind = effects[key]
          kind && [kind, value]
        end

        def parse_coding_announcer_parameter
          value, offset = @cursor.enum_value(:coding_announcers,
                                             preserve_numeric: true)
          Numbers.push_signed(@out, value, @state.integer_bits, offset,
                              "coding announcer")
          nil
        end

        def parse_scaling_mode_parameter
          mode, offset = @cursor.enum_value(:scaling_modes,
                                            preserve_numeric: true)
          Numbers.push_signed(@out, mode, @state.integer_bits, offset, "mode")
          push_real_parameter("scale factor")
          nil
        end

        def parse_colour_parameter
          parse_colour
          nil
        end

        def parse_colour_index_parameter
          value, offset = parse_uint(@state.colour_index_bits, "colour index")
          Numbers.push_unsigned(@out, value, @state.colour_index_bits, offset,
                                "colour index")
          nil
        end

        def parse_index_parameter
          value, offset = @cursor.int("index")
          Numbers.push_signed(@out, value, @state.index_bits, offset, "index")
          nil
        end

        def parse_real_parameter
          push_real_parameter("real")
          nil
        end

        def parse_vdc_parameter
          value, offset = parse_vdc_scalar("VDC value")
          push_vdc(value, offset)
          nil
        end

        def parse_size_parameter
          if size_mode == :absolute
            value, offset = parse_vdc_scalar("size")
            push_vdc(value, offset)
          else
            push_real_parameter("size")
          end
          nil
        end

        def size_mode
          case @spec.kind
          when :line_size then @state.line_width_spec_mode
          when :edge_size then @state.edge_width_spec_mode
          else @state.marker_size_spec_mode
          end
        end

        def parse_extent_parameter
          2.times do
            point, offset = parse_point("extent corner")
            push_point(point, offset)
          end
          nil
        end

        def parse_circle_parameter
          centre, offset = parse_point("centre")
          push_point(centre, offset)
          radius, radius_offset = parse_vdc_scalar("radius")
          push_vdc(radius, radius_offset)
          nil
        end

        def parse_ellipse_parameter
          3.times do
            point, offset = parse_point("ellipse point")
            push_point(point, offset)
          end
          nil
        end

        def parse_text_parameter
          position, offset = parse_point("text position")
          push_point(position, offset)
          push_final_flag
          bytes, = @cursor.string("text string")
          Numbers.push_string(@out, bytes)
          nil
        end

        def parse_restricted_text_parameter
          width, width_offset = parse_vdc_scalar("delta width")
          push_vdc(width, width_offset)
          height, height_offset = parse_vdc_scalar("delta height")
          push_vdc(height, height_offset)
          position, offset = parse_point("text position")
          push_point(position, offset)
          push_final_flag
          bytes, = @cursor.string("text string")
          Numbers.push_string(@out, bytes)
          nil
        end

        def push_final_flag
          flag, offset = parse_flag_word("final flag", "NOTFINAL", "FINAL")
          Numbers.push_signed(@out, flag, @state.integer_bits, offset,
                              "final flag")
        end

        def parse_string_list(what)
          until @cursor.empty?
            bytes, = @cursor.string(what)
            Numbers.push_string(@out, bytes)
          end
          nil
        end

        # -- coordinates and colours -----------------------------------------

        def parse_vdc_scalar(what)
          if @state.vdc_type == :real
            return @cursor.real(what, fixed: @state.vdc_real_precision.fixed?)
          end

          value, offset = @cursor.int(what)
          parse_signed_bits(value, @state.vdc_integer_bits, offset, "VDC")
          [value.to_f, offset]
        end

        def parse_point(what)
          start = @cursor.offset
          return parenthesized_point(what, start) if parenthesized?

          x, = parse_vdc_scalar(what)
          y, = parse_vdc_scalar(what)
          [[x, y], start]
        end

        def parenthesized?
          @cursor.peek&.kind == :lparen
        end

        def parenthesized_point(what, start)
          @cursor.next_token("point")
          x, x_offset = parse_vdc_scalar(what)
          if @cursor.peek&.kind == :rparen
            @cursor.wrong(@cursor.offset,
                          "parenthesized point must hold two VDC numbers")
          end
          y, = parse_vdc_scalar(what)
          close_point(x_offset)
          [[x, y], start]
        end

        def close_point(x_offset)
          token = @cursor.peek
          if token.nil?
            @cursor.wrong(x_offset,
                          "parenthesized point is not closed")
          end
          unless token.kind == :rparen
            @cursor.wrong(
              token.offset,
              "parenthesized point must hold exactly two VDC numbers",
            )
          end
          @cursor.next_token("point")
        end

        def push_vdc(value, offset)
          if @state.vdc_type == :real
            Numbers.push_real(@out, value, @state.vdc_real_precision, offset,
                              "VDC")
          else
            push_integer_vdc(value, offset)
          end
        end

        def push_integer_vdc(value, offset)
          unless value == value.to_i
            raise ClearTextError.build(
              :value_out_of_range, offset,
              detail: "VDC value #{value} is not an integer"
            )
          end
          Numbers.push_signed(@out, value.to_i, @state.vdc_integer_bits,
                              offset, "VDC")
        end

        def push_point(point, offset)
          push_vdc(point[0], offset)
          push_vdc(point[1], offset)
        end

        def parse_uint(bits, what)
          value, offset = @cursor.int(what)
          parse_unsigned_bits(value, bits, offset, what)
          [value, offset]
        end

        def parse_signed_bits(value, bits, offset, what)
          min = -(1 << (bits - 1))
          max = (1 << (bits - 1)) - 1
          return if value.between?(min, max)

          raise ClearTextError.build(
            :value_out_of_range, offset,
            detail: "#{what} value #{value} does not fit in a signed " \
                    "#{bits}-bit field"
          )
        end

        def parse_unsigned_bits(value, bits, offset, what)
          if value.negative?
            raise ClearTextError.build(
              :value_out_of_range, offset,
              detail: "#{what} value #{value} is negative"
            )
          end
          return if value <= (1 << bits) - 1

          raise ClearTextError.build(
            :value_out_of_range, offset,
            detail: "#{what} value #{value} does not fit in an unsigned " \
                    "#{bits}-bit field"
          )
        end

        def parse_colour
          if @state.colour_selection_mode == :direct
            parse_direct_colour
          else
            parse_colour_index
          end
        end

        def parse_colour_index
          value, offset = parse_uint(@state.colour_index_bits, "colour index")
          Numbers.push_unsigned(@out, value, @state.colour_index_bits, offset,
                                "colour index")
        end

        def parse_direct_colour
          parenthesized = parenthesized?
          @cursor.next_token("colour") if parenthesized
          3.times { parse_colour_component(@state.colour_bits) }
          close_colour(parenthesized,
                       "a parenthesized colour must hold three components")
        end

        def parse_colour_component(bits)
          value, offset = parse_uint(bits, "colour component")
          Numbers.push_unsigned(@out, value, bits, offset, "colour component")
        end

        def close_colour(parenthesized, detail)
          return unless parenthesized

          token = @cursor.next_token("colour")
          @cursor.wrong(token.offset, detail) unless token.kind == :rparen
        end

        def parse_colour_cell(spec, writer)
          if spec.mode == :direct
            parse_direct_colour_cell(spec.bits, writer)
          else
            value, = parse_uint(spec.bits, "colour cell")
            writer.push(value, spec.bits)
          end
        end

        def parse_direct_colour_cell(bits, writer)
          parenthesized = parenthesized?
          @cursor.next_token("colour cell") if parenthesized
          3.times do
            value, = parse_uint(bits, "colour component")
            writer.push(value, bits)
          end
          return unless parenthesized

          token = @cursor.next_token("colour cell")
          unless token.kind == :rparen
            @cursor.wrong(token.offset,
                          "a parenthesized cell holds exactly three components")
          end
        end

        # -- point lists and cell arrays -------------------------------------

        def parse_point_list_parameter
          parse_point_list(@raw.incremental, disjoint: disjoint_polyline?)
          nil
        end

        def disjoint_polyline?
          @raw.element_class == 4 && @raw.identifier == 2
        end

        def parse_point_list(incremental, disjoint: false)
          return if @cursor.empty? && !incremental

          current, offset = parse_point("point")
          push_point(current, offset)
          count = 1
          until @cursor.empty?
            point, offset = parse_point(incremental ? "delta" : "point")
            if incremental
              point = [current[0] + point[0], current[1] + point[1]]
            end
            current = point
            push_point(current, offset)
            count += 1
          end
          if disjoint && count.odd?
            @cursor.wrong(offset, "each disjoint segment needs two endpoints")
          end
        end

        def parse_polygon_set(incremental)
          current = [0.0, 0.0]
          first = true
          until @cursor.empty?
            point, offset = polygon_vertex(incremental, current, first)
            current = point
            first = false
            push_point(point, offset)
            flag, flag_offset = parse_edge_flag
            Numbers.push_signed(@out, flag, @state.integer_bits, flag_offset,
                                "edge flag")
          end
        end

        def polygon_vertex(incremental, current, first)
          return parse_point("polygon vertex") unless incremental

          delta, offset = parse_point("polygon vertex")
          point = if first
                    delta
                  else
                    [current[0] + delta[0],
                     current[1] + delta[1]]
                  end
          [point, offset]
        end

        def parse_cell_array
          3.times do
            point, offset = parse_point("cell array corner")
            push_point(point, offset)
          end
          nx, nx_offset = @cursor.int("nx")
          ny, ny_offset = @cursor.int("ny")
          validate_dimensions(nx, ny, nx_offset,
                              "cell array dimensions must be non-negative")
          local, local_offset = @cursor.int("local colour precision")
          spec = Numbers::CellSpec.from_local(@state, local, local_offset)
          push_cell_header(nx, ny, local, [nx_offset, ny_offset, local_offset])
          Numbers.push_signed(@out, 1, @state.integer_bits, local_offset,
                              "cell representation mode")
          write_cell_data(nx, ny, spec)
        end

        def parse_pattern_table
          index, index_offset = @cursor.int("pattern index")
          Numbers.push_signed(@out, index, @state.index_bits, index_offset,
                              "pattern index")
          nx, nx_offset = @cursor.int("nx")
          ny, ny_offset = @cursor.int("ny")
          validate_dimensions(nx, ny, nx_offset,
                              "pattern dimensions must be non-negative")
          local, local_offset = @cursor.int("local colour precision")
          spec = Numbers::CellSpec.from_local(@state, local, local_offset)
          push_cell_header(nx, ny, local, [nx_offset, ny_offset, local_offset])
          write_cell_data(nx, ny, spec)
        end

        def push_cell_header(columns, rows, local, offsets)
          columns_offset, rows_offset, local_offset = offsets
          Numbers.push_signed(@out, columns, @state.integer_bits,
                              columns_offset, "nx")
          Numbers.push_signed(@out, rows, @state.integer_bits, rows_offset,
                              "ny")
          Numbers.push_signed(@out, local, @state.integer_bits, local_offset,
                              "local colour precision")
        end

        def validate_dimensions(columns, rows, offset, detail)
          limit = 0xFFFFFFFF
          return if columns >= 0 && rows >= 0 &&
            columns <= limit && rows <= limit

          raise ClearTextError.build(:value_out_of_range, offset,
                                     detail: detail)
        end

        def write_cell_data(columns, rows, spec)
          writer = Numbers::BitWriter.new
          rows.times do
            writer.align16
            columns.times { parse_colour_cell(spec, writer) }
          end
          @out << writer.finish
        end

        # -- flag words ------------------------------------------------------

        def parse_flag_word(what, zero, one)
          token = @cursor.next_token(what)
          case token.kind
          when :word then flag_word(token, what, zero, one)
          when :number then flag_number(token, what)
          else @cursor.wrong(token.offset, "expected #{what}")
          end
        end

        def flag_word(token, what, zero, one)
          return [0, token.offset] if token.value == zero
          return [1, token.offset] if token.value == one

          raise ClearTextError.build(:unknown_enum_value, token.offset,
                                     vocabulary: what, value: token.value)
        end

        def flag_number(token, what)
          value = Numbers.parse_integer_literal(token.value)
          return [value, token.offset] if [0, 1].include?(value)

          raise ClearTextError.build(
            :value_out_of_range, token.offset,
            detail: "#{what} must be 0 or 1"
          )
        end

        def parse_close_type
          token = @cursor.next_token("close type")
          case token.kind
          when :word then close_type_word(token)
          when :number then close_type_number(token)
          else @cursor.wrong(token.offset, "expected a close type")
          end
        end

        def close_type_word(token)
          value = Names.close_type(token.value)
          if value.nil?
            raise ClearTextError.build(:unknown_enum_value, token.offset,
                                       vocabulary: "close type",
                                       value: token.value)
          end
          [value, token.offset]
        end

        def close_type_number(token)
          value = Numbers.parse_integer_literal(token.value)
          return [value, token.offset] if [0, 1].include?(value)

          raise ClearTextError.build(
            :value_out_of_range, token.offset,
            detail: "close type must be 0 or 1"
          )
        end

        def parse_edge_flag
          token = @cursor.next_token("edge flag")
          case token.kind
          when :word then edge_flag_word(token)
          when :number then edge_flag_number(token)
          else @cursor.wrong(token.offset, "expected an edge flag")
          end
        end

        def edge_flag_word(token)
          value = Names.edge_flag(token.value)
          if value.nil?
            raise ClearTextError.build(:unknown_enum_value, token.offset,
                                       vocabulary: "edge flag",
                                       value: token.value)
          end
          [value, token.offset]
        end

        def edge_flag_number(token)
          value = Numbers.parse_integer_literal(token.value)
          return [value, token.offset] if (0..3).cover?(value)

          raise ClearTextError.build(
            :value_out_of_range, token.offset,
            detail: "edge flag must be between 0 and 3"
          )
        end

        # -- raw element layouts ---------------------------------------------

        def parse_raw_parameter
          case @raw.element_class
          when 0 then parse_raw_delimiter
          when 1 then parse_raw_metafile_descriptor
          when 2 then parse_raw_picture_descriptor
          when 4 then parse_raw_primitive
          when 5 then parse_raw_attribute
          when 6 then parse_data_record("escape")
          when 7 then parse_external
          else parse_raw_fallback
          end
          nil
        end

        def parse_external
          return parse_data_record("application") if @raw.identifier == 2

          push_raw_enum(Names::MESSAGE_ACTIONS, "message action")
          parse_string_parameter
        end

        def parse_data_record(kind)
          push_integer("#{kind} identifier")
          record, = @cursor.string("#{kind} data record")
          Numbers.push_string(@out, record)
        end

        def parse_raw_delimiter
          case @raw.identifier
          when 0, 8 then nil
          when 6, 16 then parse_raw_identifier
          else parse_raw_fallback
          end
        end

        def parse_raw_identifier
          return if @cursor.empty?

          value, offset = @cursor.int("segment/symbol identifier")
          Numbers.push_signed(@out, value, @state.integer_bits, offset,
                              "segment/symbol identifier")
        end

        def parse_raw_metafile_descriptor
          case @raw.identifier
          when 10 then 2.times { parse_direct_colour }
          when 11 then parse_element_list
          when 12 then parse_defaults_record
          when 14 then parse_raw_charset_list
          when 18 then parse_integer_pair("segment priority", nonnegative: true)
          when 23 then parse_string_list("symbol library name")
          else parse_raw_string unless @cursor.empty?
          end
        end

        def parse_defaults_record
          bytes, offset = @cursor.string("metafile defaults")
          unless Binary::Parser.new(bytes).defaults_record?
            @cursor.wrong(offset, "invalid metafile defaults record")
          end
          @out << bytes
        end

        def parse_element_list
          text, offset = @cursor.string("element names")
          return @out << text if raw_element_list?(text, offset)

          groups = text.split(",", -1)
          if groups.empty? || groups.any? { |group| group.strip.empty? }
            @cursor.wrong(offset, "expected a list of element names")
          end
          names = groups.flat_map(&:split)
          Numbers.push_signed(@out, names.size, @state.integer_bits, offset,
                              "element count")
          names.each do |name|
            entry = Names.element_list_entry(name)
            unless entry
              raise ClearTextError.build(:unknown_element, offset, name: name)
            end

            entry.each do |index|
              Numbers.push_signed(@out, index, @state.index_bits, offset,
                                  "element index")
            end
          end
        end

        def raw_element_list?(text, offset)
          return true if Names.legacy_element_set?(text)
          return false unless Numbers.binary_payload?(text)

          binary = Numbers::BinCursor.new(text, offset)
          count = binary.read_element_list_count(@state)
          return false unless count

          count.times.all? { binary.read_element_list_entry(@state) }
        end

        def parse_integer_pair(what, nonnegative: false)
          2.times do
            value, offset = @cursor.int(what)
            if nonnegative && value.negative?
              raise ClearTextError.build(:value_out_of_range, offset,
                                         detail: "#{what} must be non-negative")
            end
            Numbers.push_signed(@out, value, @state.integer_bits, offset, what)
          end
        end

        def push_raw_enum(table, label)
          value, offset = @cursor.enum_from_table(table, label)
          Numbers.push_signed(@out, value, @state.integer_bits, offset, label)
        end

        def parse_raw_charset_list
          until @cursor.empty?
            push_raw_enum(Names::CHARSET_DESIGNATORS,
                          "character set designator")
            tail, = @cursor.string("character set tail")
            Numbers.push_string(@out, tail)
          end
        end

        def parse_raw_picture_descriptor
          case @raw.identifier
          when 8 then parse_raw_device_viewport
          when 10 then parse_raw_viewport_mapping
          when 11 then parse_raw_line_representation
          when 12 then parse_raw_marker_representation
          else parse_raw_picture_descriptor_tail
          end
        end

        def parse_raw_picture_descriptor_tail
          case @raw.identifier
          when 13 then parse_raw_text_representation
          when 14 then parse_raw_fill_representation
          when 15 then parse_raw_edge_representation
          when 16, 17 then parse_interior_style
          when 18 then parse_pattern_table
          else parse_raw_fallback
          end
        end

        def parse_interior_style
          case @raw.mnemonic
          when "HATCHSTYLEDEF" then return parse_hatch_definition
          when "GEOPATDEF" then return parse_geometric_pattern
          end

          token = @cursor.peek
          if token&.kind == :string && legacy_extended_style?(token.value)
            return parse_raw_string
          end

          loop do
            parse_integer_pair("interior style")
            break if @cursor.remaining < 2
          end
        end

        def parse_geometric_pattern
          push_index_parameter("geometric pattern index")
          segment, offset = @cursor.int("segment identifier")
          Numbers.push_signed(@out, segment, @state.name_bits, offset,
                              "segment identifier")
          parse_extent_parameter
        end

        def parse_hatch_definition
          push_index_parameter("hatch index")
          push_raw_enum(Names::HATCH_STYLES, "hatch style")
          5.times { parse_vdc_parameter }
          count = push_integer("hatch line count", positive: true)
          count.times { push_integer("gap width", positive: true) }
          count.times { push_integer("line type") }
        end

        def push_integer(what, positive: false)
          value, offset = @cursor.int(what)
          if positive && !value.positive?
            raise ClearTextError.build(:value_out_of_range, offset,
                                       detail: "#{what} must be positive")
          end
          Numbers.push_signed(@out, value, @state.integer_bits, offset, what)
          value
        end

        # Older writers quoted extended binary styles. Accept only records
        # that are distinguishable from an ordinary quoted string.
        def legacy_extended_style?(bytes)
          pair_size = 2 * (@state.integer_bits / 8)
          bytes.bytesize > pair_size && (bytes.bytesize % pair_size).zero? &&
            Numbers.binary_payload?(bytes)
        end

        def parse_raw_device_viewport
          2.times do
            point, offset = parse_point("device viewport corner")
            push_point(point, offset)
          end
        end

        def parse_raw_viewport_mapping
          push_raw_enum(Names::VIEWPORT_MAPPINGS, "viewport mapping")
          2.times do
            push_raw_enum(Names::VIEWPORT_ALIGNMENTS, "viewport alignment")
          end
        end

        def parse_raw_line_representation
          push_index_parameter("bundle index")
          push_index_parameter("line type")
          push_real_parameter("line width")
          parse_colour
        end

        def parse_raw_marker_representation
          push_index_parameter("bundle index")
          push_index_parameter("marker type")
          push_real_parameter("marker size")
          parse_colour
        end

        def parse_raw_text_representation
          push_index_parameter("bundle index")
          push_index_parameter("font index")
          precision, offset = @cursor.enum_value(:text_precisions)
          Numbers.push_signed(@out, precision, @state.index_bits, offset,
                              "text precision")
          push_real_parameter("character spacing")
          push_real_parameter("character expansion")
          parse_colour
        end

        def parse_raw_fill_representation
          push_index_parameter("bundle index")
          style, offset = @cursor.enum_value(:interior_styles)
          Numbers.push_signed(@out, style, @state.index_bits, offset,
                              "interior style")
          parse_colour
          push_index_parameter("pattern index")
          push_index_parameter("hatch index")
        end

        def parse_raw_edge_representation
          push_index_parameter("bundle index")
          push_index_parameter("edge type")
          push_real_parameter("edge width")
          parse_colour
        end

        def push_index_parameter(what)
          value, offset = @cursor.int(what)
          Numbers.push_signed(@out, value, @state.index_bits, offset, what)
        end

        def push_real_parameter(what)
          precision = @state.real_precision
          value, offset = @cursor.real(what, fixed: precision.fixed?)
          Numbers.push_real(@out, value, precision, offset, what)
        end

        def parse_raw_primitive
          case @raw.identifier
          when 9 then parse_cell_array
          when 10 then parse_raw_gdp
          else parse_raw_primitive_tail
          end
        end

        def parse_raw_primitive_tail
          case @raw.identifier
          when 13 then parse_raw_arc3pt(false)
          when 14 then parse_raw_arc3pt(true)
          when 15 then parse_raw_arc_ctr(false)
          when 16 then parse_raw_arc_ctr(true)
          else parse_raw_primitive_tail_more
          end
        end

        def parse_raw_primitive_tail_more
          case @raw.identifier
          when 18 then parse_raw_ellipse_arc(false)
          when 19 then parse_raw_ellipse_arc(true)
          else parse_raw_fallback
          end
        end

        def parse_raw_gdp
          id, offset = @cursor.int("GDP identifier")
          Numbers.push_signed(@out, id, @state.integer_bits, offset,
                              "GDP identifier")
          until @cursor.empty?
            point, point_offset = parse_point("GDP point")
            push_point(point, point_offset)
          end
        end

        def parse_raw_arc3pt(close)
          3.times do
            point, offset = parse_point("arc point")
            push_point(point, offset)
          end
          push_close_type if close
        end

        def parse_raw_arc_ctr(close)
          centre, offset = parse_point("centre")
          push_point(centre, offset)
          2.times do
            vector, vector_offset = parse_point("arc vector")
            push_point(vector, vector_offset)
          end
          radius, radius_offset = parse_vdc_scalar("radius")
          push_vdc(radius, radius_offset)
          push_close_type if close
        end

        def parse_raw_ellipse_arc(close)
          3.times do
            point, offset = parse_point("ellipse point")
            push_point(point, offset)
          end
          2.times do
            vector, vector_offset = parse_point("arc vector")
            push_point(vector, vector_offset)
          end
          push_close_type if close
        end

        def push_close_type
          close, offset = parse_close_type
          Numbers.push_signed(@out, close, @state.integer_bits, offset,
                              "close type")
        end

        def parse_raw_attribute
          case @raw.identifier
          when 16 then parse_raw_orientation
          when 18 then parse_raw_text_alignment
          else parse_raw_fallback
          end
        end

        def parse_raw_orientation
          2.times do
            vector, offset = parse_point("orientation vector")
            push_point(vector, offset)
          end
        end

        def parse_raw_text_alignment
          push_raw_enum(Names::HORIZONTAL_ALIGNMENTS, "horizontal alignment")
          push_raw_enum(Names::VERTICAL_ALIGNMENTS, "vertical alignment")
          push_real_parameter("continuous horizontal alignment")
          push_real_parameter("continuous vertical alignment")
        end

        def parse_raw_fallback
          return if @cursor.empty?
          return parse_raw_string if @cursor.remaining == 1 &&
            @cursor.peek.kind == :string

          first = true
          until @cursor.empty?
            token = @cursor.next_token("raw parameter")
            @out << " " unless first
            first = false
            append_raw_token(token)
          end
        end

        def parse_raw_string
          bytes, = @cursor.string("raw parameter list")
          @out << bytes
        end

        def append_raw_token(token)
          case token.kind
          when :word, :number then @out << token.value
          when :string then append_escaped_raw_string(token.value)
          when :lparen then @out << "("
          when :rparen then @out << ")"
          end
        end

        def append_escaped_raw_string(bytes)
          @out << "'"
          bytes.each_byte do |byte|
            @out << "'" if byte == 0x27
            @out << byte
          end
          @out << "'"
        end
      end
    end
  end
end
