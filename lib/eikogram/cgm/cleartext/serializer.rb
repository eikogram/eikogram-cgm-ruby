# frozen_string_literal: true

module Eikogram
  module Cgm
    module ClearText
      # Serializes a document to canonical clear-text octets (ISO/IEC 8632-4).
      # Every element is rendered from its canonical binary parameter octets
      # with the precision state in force at that element, one element per
      # line, terminated by a semicolon and a newline.
      class Serializer
        # Canonical spelling is independent of the element layout. Names
        # supplies uppercase mnemonics and vocabulary words. Separate tokens
        # with a single space and tuple components with a bare comma. Keep
        # string octets verbatim except for doubled apostrophes and tildes.
        module Canonical
          private

          def render(name, tokens = [])
            out = name.b
            tokens.each { |token| out << " " << token }
            out << ";\n"
          end

          def tuple(*components)
            "(#{components.join(',')})"
          end

          def format_integer(value)
            value.to_s
          end

          # Keep the round-tripping decimal digits of the decoded value.
          # Use plain integers below 10^16 and normalize scientific notation
          # to an uppercase E with no plus sign or exponent padding.
          def format_float(value)
            return "0" if value.zero?
            if value.abs < 1e16 && value == value.to_i
              return format_integer(value.to_i)
            end

            mantissa, exponent = value.to_s.split("e", 2)
            return mantissa unless exponent

            "#{mantissa.delete_suffix('.0')}E#{exponent.to_i}"
          end

          # A reduced fixed-point fraction has denominator 2^places.
          # Multiplying its numerator by 5^places gives exact decimal digits.
          def exact_decimal(value)
            places = value.denominator.bit_length - 1
            digits = (value.numerator.abs * (5**places)).to_s
            sign = value.negative? ? "-" : ""
            exponent = digits.size - places - 1
            if exponent >= 16 || exponent < -4
              digits = digits.sub(/0+\z/, "")
              digits.insert(1, ".") if digits.size > 1
              return "#{sign}#{digits}E#{exponent}"
            end

            digits = digits.rjust(places + 1, "0")
            digits.insert(-places - 1, ".") if places.positive?
            sign + digits
          end

          def format_string(bytes)
            "'".b << bytes.gsub(/['~]/n) { |char| char * 2 } << "'"
          end
        end
        private_constant :Canonical

        include Canonical

        def initialize(document)
          @document = document
        end

        def serialize
          state = State.defaults
          out = +"".b
          @document.elements.each do |element|
            out << serialize_element(element, state)
          end
          out
        end

        private

        def serialize_element(element, state, compact: false)
          spec = resolve_spec(element)
          cursor = Numbers::BinCursor.new(element.octets, element.offset)
          if element.element_class == 1 && element.identifier == 12
            return serialize_defaults(cursor, state)
          end

          formatter = ElementFormatter.new(element, spec, cursor, state)
          tokens, effect = formatter.format(compact: compact)
          name = formatter.mnemonic || canonical_name(element, spec)
          text = render(name, tokens)
          apply_effect_or_raise(state, effect, element)
          text
        end

        def serialize_defaults(cursor, state)
          frames = []
          parser = Binary::Parser.new(cursor.data)
          unless parser.defaults_record? { |frame| frames << frame }
            raise cursor.error("invalid metafile defaults record")
          end

          defaults_block(frames, state, cursor.data) ||
            render("BEGMFDEFAULTS", [format_string(cursor.data)])
        end

        # Formatting can round a real out of range or discard parameter
        # bits even in a canonical frame. Expand only if the reader can
        # reconstruct the entire record with the same starting state.
        def defaults_block(frames, state, data)
          local_state = state.dup
          out = render("BEGMFDEFAULTS")
          # Defaults have a lossless quoted form when compact decimal
          # parameters cannot reproduce the record.
          frames.each do |frame|
            out << serialize_element(frame, local_state, compact: true)
          end
          out << render("ENDMFDEFAULTS")
          elements = Parser.new(out).parse(initial_state: state).elements
          out if elements.one? && elements.first.octets == data
        rescue ClearTextError
          nil
        end

        def resolve_spec(element)
          spec = Catalogue.resolve(element.element_class, element.identifier)
          return spec unless spec.equal?(Catalogue::UNTYPED)

          raise ClearTextError.build(
            :unknown_element, element.offset,
            name: generic_name(element)
          )
        end

        def canonical_name(element, spec)
          name = Names.canonical_name(element.element_class, element.identifier)
          return name if name

          raise ClearTextError.build(:unknown_element, element.offset,
                                     name: spec.name)
        end

        def generic_name(element)
          "CLASS #{element.element_class} ELEMENT #{element.identifier}"
        end

        def apply_effect_or_raise(state, effect, element)
          return if effect.nil? || Effects.apply?(state, effect)

          raise ClearTextError.build(
            :malformed_binary_parameters, element.offset,
            detail: "the element's state transition was rejected"
          )
        end

        # Renders one element's canonical binary parameter octets into its
        # clear-text tokens. +format+ returns the tokens and the state
        # transition that the element carries out after its parameters decode.
        # rubocop:disable-next Metrics/ClassLength
        class ElementFormatter
          include Canonical

          attr_reader :mnemonic

          def initialize(element, spec, cursor, state)
            @class = element.element_class
            @id = element.identifier
            # Frames from a defaults record carry octets only.
            @parameters = element.parameters if element.respond_to?(:parameters)
            @spec = spec
            @cursor = cursor
            @state = state
            @tokens = []
            @element_offset = element.offset
          end

          def format(compact: false)
            @compact = compact
            effect = format_parameters
            effect = [:reset_picture] if @class.zero? && @id == 3
            ensure_consumed
            [@tokens, effect]
          end

          private

          def ensure_consumed
            return if @cursor.empty?

            raise ClearTextError.build(
              :malformed_binary_parameters, @element_offset,
              detail: "#{@cursor.remaining_len} trailing parameter octets"
            )
          end

          # The dispatch over the parameter layouts that the inventory defines.
          # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
          def format_parameters
            case @spec.kind
            when :empty then nil
            when :string then format_string_parameter
            when :application_structure, :application_structure_attribute
              format_aps_parameters
            when :version then format_version_parameter
            when :precision then format_precision_parameter
            when :real_precision then format_real_precision_parameter
            when :vdc_type then format_vdc_type_parameter
            when :enum then format_enum_parameter
            when :coding_announcer then format_coding_announcer_parameter
            when :scaling_mode then format_scaling_mode_parameter
            when :colour then format_colour_parameter
            when :colour_index then format_colour_index_parameter
            when :index then format_index_parameter
            when :real then format_real_parameter
            when :vdc then format_vdc_parameter
            when :line_size, :edge_size, :marker_size
              format_size_parameter
            when :point_list then format_point_list_parameter
            when :polygon_set then format_polygon_set
            when :extent then format_extent_parameter
            when :circle then format_circle_parameter
            when :ellipse then format_ellipse_parameter
            when :text then format_text_parameter
            when :restricted_text then format_restricted_text_parameter
            when :font_list then format_string_list("font name")
            when :raw then format_raw_parameter
            end
          end

          # -- tokens --------------------------------------------------------

          def format_real(value, precision = @state.real_precision)
            text = format_float(value.to_f)
            return text if @compact || !precision.fixed?

            scale = 1 << precision.fraction_bits
            return text if (Rational(text) * scale).round == value * scale

            exact_decimal(value)
          end

          def token_or_signed(name, value)
            name ? name.b : format_integer(value)
          end

          def required_name(name, value, label)
            return name if name

            raise @cursor.error("unknown #{label} value #{value}")
          end

          # -- parameter layouts ---------------------------------------------

          def format_string_parameter
            bytes = @cursor.read_string("string")
            @tokens << format_string(bytes)
            nil
          end

          def format_aps_parameters
            2.times { format_string_parameter }
            return if @spec.kind == :application_structure_attribute

            value = @cursor.read_signed(16, "APS inheritance")
            @tokens << token_or_signed(Names::APS_INHERITANCE.key(value), value)
            nil
          end

          def format_version_parameter
            value = @cursor.read_signed(@state.integer_bits, "version")
            @tokens << format_integer(value)
            nil
          end

          def format_precision_parameter
            value = @cursor.read_signed(@state.integer_bits, "precision")
            bits = Numbers.precision_bits(value)
            raise_unsupported_precision(value) if bits.nil?
            if @parameters.is_a?(Parameters::ColourRange)
              value = @parameters.unsigned_maximum
            end
            @tokens << format_integer(value)
            [@spec.apply, bits]
          end

          def raise_unsupported_precision(value)
            raise ClearTextError.build(
              :unsupported_precision, @element_offset, value: value
            )
          end

          def format_real_precision_parameter
            form = @cursor.read_signed(@state.integer_bits,
                                       "real precision form")
            first = @cursor.read_signed(@state.integer_bits,
                                        "real precision width")
            second = @cursor.read_signed(@state.integer_bits,
                                         "real precision width")
            precision = real_precision(form, first, second)
            @tokens << (form.zero? ? "FIXED".b : "FLOATING".b)
            @tokens << format_integer(first)
            @tokens << format_integer(second)
            real_precision_effect(precision)
          end

          def real_precision(form, first, second)
            precision = Numbers.real_form_from_parts(form, first, second)
            return precision if precision

            raise ClearTextError.build(
              :malformed_binary_parameters, @element_offset,
              detail: "invalid real precision form"
            )
          end

          def real_precision_effect(precision)
            if [@class, @id] == [1, 5]
              [:real_precision, precision]
            else
              [:vdc_real_precision, precision]
            end
          end

          def format_vdc_type_parameter
            value = @cursor.read_signed(@state.integer_bits, "VDC type")
            @tokens << token_or_signed(Names.vocabulary_name(:vdc_types, value),
                                       value)
            [:vdc_type, value]
          end

          def format_enum_parameter
            value = @cursor.read_signed(@state.integer_bits,
                                        "enumerated value")
            name = Names.vocabulary_name(@spec.vocabulary, value)
            unless Names.preserve_numeric_enum?(@spec, @class, @id)
              required_name(name, value, @spec.name)
            end
            @tokens << token_or_signed(name, value)
            enum_effect(value)
          end

          def enum_effect(value)
            effects = {
              [2, 2] => :colour_selection_mode,
              [2, 3] => :line_width_spec_mode,
              [2, 4] => :marker_size_spec_mode,
              [2, 5] => :edge_width_spec_mode,
            }
            kind = effects[[@class, @id]]
            kind && [kind, value]
          end

          def format_coding_announcer_parameter
            value = @cursor.read_signed(@state.integer_bits,
                                        "coding announcer")
            @tokens << token_or_signed(
              Names.vocabulary_name(:coding_announcers, value), value
            )
            nil
          end

          def format_scaling_mode_parameter
            mode = @cursor.read_signed(@state.integer_bits, "scaling mode")
            @tokens << token_or_signed(Names.vocabulary_name(:scaling_modes,
                                                             mode), mode)
            factor = @cursor.read_real(@state.real_precision, "scale factor")
            @tokens << format_real(factor)
            nil
          end

          def format_colour_parameter
            format_colour
            nil
          end

          def format_colour_index_parameter
            value = @cursor.read_unsigned(@state.colour_index_bits,
                                          "colour index")
            @tokens << format_integer(value)
            nil
          end

          def format_index_parameter
            value = @cursor.read_signed(@state.index_bits, "index")
            @tokens << format_integer(value)
            nil
          end

          def format_real_parameter
            value = @cursor.read_real(@state.real_precision, "real")
            @tokens << format_real(value)
            nil
          end

          def format_vdc_parameter
            @tokens << format_vdc
            nil
          end

          def format_size_parameter
            if size_mode == :absolute
              @tokens << format_vdc
            else
              value = @cursor.read_real(@state.real_precision, "size")
              @tokens << format_real(value)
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

          def format_point_list_parameter
            # A disjoint polyline holds whole segments: read points in pairs,
            # so that an unpaired endpoint is rejected as truncated.
            step = @class == 4 && @id == 2 ? 2 : 1
            until @cursor.empty?
              step.times { @tokens << format_point }
            end
            nil
          end

          def format_extent_parameter
            @tokens << format_point
            @tokens << format_point
            nil
          end

          def format_circle_parameter
            @tokens << format_point
            @tokens << format_vdc
            nil
          end

          def format_ellipse_parameter
            3.times { @tokens << format_point }
            nil
          end

          def format_text_parameter
            @tokens << format_point
            @tokens << flag_token(@cursor.read_signed(@state.integer_bits,
                                                      "final flag"))
            @tokens << format_string(@cursor.read_string("text string"))
            nil
          end

          def format_restricted_text_parameter
            @tokens << format_vdc
            @tokens << format_vdc
            @tokens << format_point
            @tokens << flag_token(@cursor.read_signed(@state.integer_bits,
                                                      "final flag"))
            @tokens << format_string(@cursor.read_string("text string"))
            nil
          end

          def flag_token(flag)
            case flag
            when 0 then "NOTFINAL".b
            when 1 then "FINAL".b
            else format_integer(flag)
            end
          end

          def format_string_list(what)
            until @cursor.empty?
              @tokens << format_string(@cursor.read_string(what))
            end
            nil
          end

          # -- coordinates and colours ---------------------------------------

          def format_vdc
            if @state.vdc_type == :integer
              value = @cursor.read_signed(@state.vdc_integer_bits, "VDC")
              format_integer(value)
            else
              value = @cursor.read_real(@state.vdc_real_precision, "VDC")
              format_real(value, @state.vdc_real_precision)
            end
          end

          def format_point
            tuple(format_vdc, format_vdc)
          end

          def format_colour
            if @state.colour_selection_mode == :indexed
              @tokens << format_integer(
                @cursor.read_unsigned(@state.colour_index_bits, "colour index"),
              )
            else
              format_direct_colour
            end
          end

          def format_direct_colour
            3.times do
              @tokens << format_integer(
                @cursor.read_unsigned(@state.colour_bits, "colour component"),
              )
            end
          end

          def format_colour_cell(reader, spec)
            if spec.mode == :direct
              red = read_cell(reader, spec.bits)
              green = read_cell(reader, spec.bits)
              blue = read_cell(reader, spec.bits)
              @tokens << tuple(red, green, blue)
            else
              @tokens << format_integer(read_cell(reader, spec.bits))
            end
          end

          def read_cell(reader, bits)
            value = reader.read(bits)
            return value unless value.nil?

            raise ClearTextError.build(
              :malformed_binary_parameters, 0,
              detail: "cell data is truncated"
            )
          end

          # -- raw element layouts -------------------------------------------

          def format_raw_parameter
            case @class
            when 0 then format_raw_delimiter
            when 1 then format_raw_metafile_descriptor
            when 2 then format_raw_picture_descriptor
            when 4 then format_raw_primitive
            when 5 then format_raw_attribute
            when 6 then format_data_record("escape")
            when 7 then format_external
            else format_raw_fallback
            end
            nil
          end

          def format_external
            return format_data_record("application") if @id == 2

            format_named_integer(Names::MESSAGE_ACTIONS, "message action")
            format_string_parameter
          end

          def format_named_integer(table, label)
            value = @cursor.read_signed(@state.integer_bits, label)
            @tokens << required_name(table.key(value), value, label)
          end

          def format_data_record(kind)
            identifier = @cursor.read_signed(@state.integer_bits,
                                             "#{kind} identifier")
            @tokens << format_integer(identifier)
            record = @cursor.read_string("#{kind} data record")
            @tokens << format_string(record)
          end

          def format_raw_delimiter
            case @id
            when 0, 8 then nil
            when 6, 16 then format_raw_identifier
            else format_raw_fallback
            end
          end

          def format_raw_identifier
            return if @cursor.empty?

            value = @cursor.read_signed(@state.integer_bits, "identifier")
            @tokens << format_integer(value)
          end

          def format_raw_metafile_descriptor
            case @id
            when 10 then 2.times { format_direct_colour }
            when 11 then format_element_list
            when 14 then format_raw_charset_list
            when 18
              format_integer_pair("segment priority", nonnegative: true)
            when 23 then format_string_list("symbol library name")
            else format_raw_fallback
            end
          end

          def format_element_list
            if Names.legacy_element_set?(@cursor.remaining_bytes)
              return format_raw_fallback
            end

            count = @cursor.read_element_list_count(@state)
            unless count
              raise @cursor.error("element count does not match the list")
            end

            names = Array.new(count) do
              entry = @cursor.read_element_list_entry(@state)
              unless entry
                raise @cursor.error("invalid element class or identifier")
              end

              Names.element_list_name(*entry)
            end
            if names.empty? || names.include?(nil)
              unless Numbers.binary_payload?(@cursor.data)
                raise @cursor.error("ambiguous binary element list")
              end

              return format_raw_fallback
            end
            @tokens << format_string(names.join(" "))
          end

          def format_integer_pair(what, nonnegative: false)
            2.times do
              value = @cursor.read_signed(@state.integer_bits, what)
              if nonnegative && value.negative?
                raise @cursor.error("#{what} must be non-negative")
              end

              @tokens << format_integer(value)
            end
          end

          def format_raw_charset_list
            until @cursor.empty?
              designator = @cursor.read_signed(@state.integer_bits,
                                               "character set designator")
              @tokens << required_name(
                Names.charset_designator_name(designator), designator,
                "character set designator"
              )
              tail = @cursor.read_string("character set tail")
              @tokens << format_string(tail)
            end
          end

          def format_raw_picture_descriptor
            case @id
            when 8 then format_raw_device_viewport
            when 10 then format_raw_viewport_mapping
            when 11 then format_raw_line_representation
            when 12 then format_raw_marker_representation
            else format_raw_picture_descriptor_tail
            end
          end

          def format_raw_picture_descriptor_tail
            case @id
            when 13 then format_raw_text_representation
            when 14 then format_raw_fill_representation
            when 15 then format_raw_edge_representation
            when 16, 17 then format_interior_style
            when 18 then format_pattern_table
            else format_raw_fallback
            end
          end

          def format_interior_style
            # Keep the legacy pair form where it is lossless. Mixed-width
            # definitions need the index, name and VDC field layouts.
            pair_size = 2 * (@state.integer_bits / 8)
            unless (@cursor.remaining_len % pair_size).zero?
              return format_hatch_definition if @id == 16

              return format_geometric_pattern
            end

            loop do
              format_integer_pair("interior style")
              break if @cursor.empty?
            end
          end

          def format_geometric_pattern
            @mnemonic = "GEOPATDEF"
            format_index_parameter
            segment = @cursor.read_signed(@state.name_bits,
                                          "segment identifier")
            @tokens << format_integer(segment)
            format_extent_parameter
          end

          def format_hatch_definition
            @mnemonic = "HATCHSTYLEDEF"
            format_index_parameter
            format_named_integer(Names::HATCH_STYLES, "hatch style")
            5.times { @tokens << format_vdc }
            count = format_positive_integer("hatch line count")
            count.times { format_positive_integer("gap width") }
            count.times do
              value = @cursor.read_signed(@state.integer_bits, "line type")
              @tokens << format_integer(value)
            end
          end

          def format_positive_integer(what)
            value = @cursor.read_signed(@state.integer_bits, what)
            unless value.positive?
              raise @cursor.error("#{what} must be positive")
            end

            @tokens << format_integer(value)
            value
          end

          def format_raw_device_viewport
            @tokens << format_point
            @tokens << format_point
          end

          def format_raw_viewport_mapping
            first = @cursor.read_signed(@state.integer_bits, "viewport mapping")
            second = @cursor.read_signed(@state.integer_bits,
                                         "viewport horizontal mapping")
            third = @cursor.read_signed(@state.integer_bits,
                                        "viewport vertical mapping")
            @tokens << required_name(Names.viewport_mapping_name(first),
                                     first, "viewport mapping")
            @tokens << required_name(Names.viewport_alignment_name(second),
                                     second, "horizontal viewport alignment")
            @tokens << required_name(Names.viewport_vertical_name(third),
                                     third, "vertical viewport alignment")
          end

          def format_raw_line_representation
            index = @cursor.read_signed(@state.index_bits, "bundle index")
            line_type = @cursor.read_signed(@state.index_bits, "line type")
            width = @cursor.read_real(@state.real_precision, "line width")
            @tokens << format_integer(index)
            @tokens << format_integer(line_type)
            @tokens << format_real(width)
            format_colour
          end

          def format_raw_marker_representation
            index = @cursor.read_signed(@state.index_bits, "bundle index")
            marker_type = @cursor.read_signed(@state.index_bits, "marker type")
            size = @cursor.read_real(@state.real_precision, "marker size")
            @tokens << format_integer(index)
            @tokens << format_integer(marker_type)
            @tokens << format_real(size)
            format_colour
          end

          def format_raw_text_representation
            index = @cursor.read_signed(@state.index_bits, "bundle index")
            font = @cursor.read_signed(@state.index_bits, "font index")
            precision = @cursor.read_signed(@state.index_bits, "text precision")
            spacing = @cursor.read_real(@state.real_precision,
                                        "character spacing")
            expansion = @cursor.read_real(@state.real_precision,
                                          "character expansion")
            @tokens << format_integer(index)
            @tokens << format_integer(font)
            @tokens << required_name(
              Names.vocabulary_name(:text_precisions, precision), precision,
              "text precision"
            )
            @tokens << format_real(spacing)
            @tokens << format_real(expansion)
            format_colour
          end

          def format_raw_fill_representation
            index = @cursor.read_signed(@state.index_bits, "bundle index")
            style = @cursor.read_signed(@state.index_bits, "interior style")
            @tokens << format_integer(index)
            @tokens << required_name(
              Names.vocabulary_name(:interior_styles, style), style,
              "interior style"
            )
            format_colour
            pattern = @cursor.read_signed(@state.index_bits, "pattern index")
            hatch = @cursor.read_signed(@state.index_bits, "hatch index")
            @tokens << format_integer(pattern)
            @tokens << format_integer(hatch)
          end

          def format_raw_edge_representation
            index = @cursor.read_signed(@state.index_bits, "bundle index")
            edge_type = @cursor.read_signed(@state.index_bits, "edge type")
            width = @cursor.read_real(@state.real_precision, "edge width")
            @tokens << format_integer(index)
            @tokens << format_integer(edge_type)
            @tokens << format_real(width)
            format_colour
          end

          def format_pattern_table
            index = @cursor.read_signed(@state.index_bits, "pattern index")
            nx = @cursor.read_signed(@state.integer_bits, "nx")
            ny = @cursor.read_signed(@state.integer_bits, "ny")
            local = @cursor.read_signed(@state.integer_bits,
                                        "local colour precision")
            @tokens << format_integer(index)
            @tokens << format_integer(nx)
            @tokens << format_integer(ny)
            @tokens << format_integer(local)
            validate_dimensions(nx, ny, "negative pattern dimensions")
            spec = Numbers::CellSpec.from_local(@state, local,
                                                @element_offset)
            read_cell_rows(nx, ny, spec)
          end

          def format_raw_primitive
            case @id
            when 9 then format_raw_cell_array
            when 10 then format_raw_gdp
            else format_raw_primitive_tail
            end
          end

          def format_raw_primitive_tail
            case @id
            when 13 then format_raw_arc3pt(false)
            when 14 then format_raw_arc3pt(true)
            when 15 then format_raw_arc_ctr(false)
            when 16 then format_raw_arc_ctr(true)
            else format_raw_primitive_tail_more
            end
          end

          def format_raw_primitive_tail_more
            case @id
            when 18 then format_raw_ellipse_arc(false)
            when 19 then format_raw_ellipse_arc(true)
            else format_raw_fallback
            end
          end

          def format_polygon_set
            until @cursor.empty?
              @tokens << format_point
              flag = @cursor.read_signed(@state.integer_bits, "edge flag")
              @tokens << token_or_signed(Names.edge_flag_name(flag), flag)
            end
          end

          def format_raw_cell_array
            3.times { @tokens << format_point }
            nx = @cursor.read_signed(@state.integer_bits, "nx")
            ny = @cursor.read_signed(@state.integer_bits, "ny")
            local = @cursor.read_signed(@state.integer_bits,
                                        "local colour precision")
            mode = @cursor.read_signed(@state.integer_bits,
                                       "cell representation mode")
            validate_dimensions(nx, ny, "negative cell array dimensions")
            validate_cell_mode(mode)
            @tokens << format_integer(nx)
            @tokens << format_integer(ny)
            @tokens << format_integer(local)
            spec = Numbers::CellSpec.from_local(@state, local,
                                                @element_offset)
            read_cell_rows(nx, ny, spec)
          end

          def validate_dimensions(columns, rows, detail)
            return if columns >= 0 && rows >= 0

            raise ClearTextError.build(
              :malformed_binary_parameters, @element_offset, detail: detail
            )
          end

          def validate_cell_mode(mode)
            return if mode == 1

            raise ClearTextError.build(
              :malformed_binary_parameters, @element_offset,
              detail: "cell representation mode #{mode} cannot be rendered"
            )
          end

          def read_cell_rows(columns, rows, spec)
            reader = Numbers::BitReader.new(@cursor.remaining_bytes)
            rows.times do
              reader.align16
              columns.times { format_colour_cell(reader, spec) }
            end
            @cursor.consume_rest
          end

          def format_raw_gdp
            gdp_id = @cursor.read_signed(@state.integer_bits, "GDP identifier")
            @tokens << format_integer(gdp_id)
            @tokens << format_point until @cursor.empty?
          end

          def format_raw_arc3pt(close)
            3.times { @tokens << format_point }
            append_close_type if close
          end

          def format_raw_arc_ctr(close)
            3.times { @tokens << format_point }
            @tokens << format_vdc
            append_close_type if close
          end

          def format_raw_ellipse_arc(close)
            5.times { @tokens << format_point }
            append_close_type if close
          end

          def append_close_type
            close = @cursor.read_signed(@state.integer_bits, "close type")
            @tokens << token_or_signed(Names.close_type_name(close), close)
          end

          def format_raw_attribute
            case @id
            when 16 then format_raw_orientation
            when 18 then format_raw_text_alignment
            else format_raw_fallback
            end
          end

          def format_raw_orientation
            @tokens << format_point
            @tokens << format_point
          end

          def format_raw_text_alignment
            h = @cursor.read_signed(@state.integer_bits,
                                    "horizontal alignment")
            v = @cursor.read_signed(@state.integer_bits, "vertical alignment")
            ch = @cursor.read_real(@state.real_precision,
                                   "continuous horizontal alignment")
            cv = @cursor.read_real(@state.real_precision,
                                   "continuous vertical alignment")
            horizontal = Names.horizontal_alignment_name(h)
            vertical = Names.vertical_alignment_name(v)
            unless horizontal && vertical
              raise @cursor.error("unknown text alignment (#{h}, #{v})")
            end

            @tokens << horizontal << vertical
            @tokens << format_real(ch)
            @tokens << format_real(cv)
          end

          def format_raw_fallback
            # A missing name may be discovered partway through a list.
            # Preserve the complete element, including any fields already read.
            data = @cursor.data
            @tokens << format_string(data) unless data.empty?
            @cursor.consume_rest
          end
        end
      end
    end
  end
end
