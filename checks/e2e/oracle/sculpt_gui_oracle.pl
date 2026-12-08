#!/usr/bin/env perl
use strict;
use warnings;

# Sculpt GUI oracle (quick, heuristic).
# Purpose: classify screenshot regions into known Sculpt/Genode UI classes.
# Input: PPM (P6). No external deps.
# Usage:
#   sculpt_gui_oracle.pl <image.ppm> [--mode gui|error|auto] [--profile ref|configured|all]
#
# Design notes:
# - Per region exactly ONE class must match; 0 or >1 matches => unknown/AMBIGUOUS (no false positive).
# - "Quick/error-prone resolution oracle" is reported but never sufficient alone.
# - Regions are semantic components (button/menu/tree/logo/banner), not just color blobs.
# - Coordinates are reference-space rectangles scaled to actual image size.

my $image_path = shift @ARGV or die "usage: $0 image.ppm [--mode gui|error|auto] [--profile ref|configured|all]\n";
my $mode = 'auto';
my $profile = 'all';
while (@ARGV) {
  my $arg = shift @ARGV;
  if ($arg eq '--mode') { $mode = shift(@ARGV) || 'auto'; }
  elsif ($arg eq '--profile') { $profile = shift(@ARGV) || 'all'; }
  else { die "unknown arg: $arg\n"; }
}

open my $image_fh, '<', $image_path or die "open $image_path: $!";
binmode $image_fh;
my $magic = <$image_fh>; die "not P6 PPM" unless $magic =~ /^P6/;
my $dims = <$image_fh>; while ($dims =~ /^#/) { $dims = <$image_fh>; }
chomp $dims; my ($image_width, $image_height) = split ' ', $dims;
my $max_value = <$image_fh>; chomp $max_value;
my $pixel_data = '';
read($image_fh, $pixel_data, $image_width * $image_height * 3) or die "short PPM read";
close $image_fh;

sub read_pixel_rgb {
  my ($x, $y) = @_;
  my $offset = ($y * $image_width + $x) * 3;
  return unpack('CCC', substr($pixel_data, $offset, 3));
}

# Sculpt desktop background is dark blue/cyan-ish; treat as "background" for structure metrics.
sub is_sculpt_background_blue {
  my ($red, $green, $blue) = @_;
  return ($red < 45 && $green < 50 && $blue < 75);
}

sub pixel_luminance {
  my ($red, $green, $blue) = @_;
  return 0.2126 * $red + 0.7152 * $green + 0.0722 * $blue;
}

# Scale a rectangle from reference image coordinates to actual image coordinates.
sub scale_rectangle_to_image {
  my ($x0, $y0, $x1, $y1, $reference_width, $reference_height) = @_;
  return (
    int($x0 * $image_width  / $reference_width  + 0.5),
    int($y0 * $image_height / $reference_height + 0.5),
    int($x1 * $image_width  / $reference_width  + 0.5),
    int($y1 * $image_height / $reference_height + 0.5),
  );
}

# Compute simple, explainable metrics for a rectangular region.
# Metrics are used as a semantic fingerprint (fill, luminance, edges, row structure, segments).
sub compute_region_metrics {
  my ($x0, $y0, $x1, $y1) = @_;
  $x0 = 0 if $x0 < 0; $y0 = 0 if $y0 < 0;
  $x1 = $image_width  if $x1 > $image_width;
  $y1 = $image_height if $y1 > $image_height;
  my $total_pixels = ($x1 - $x0) * ($y1 - $y0);
  $total_pixels = 1 if $total_pixels <= 0;

  my ($non_background_pixels, $bright_pixels, $mid_pixels, $dark_pixels, $black_pixels) = (0, 0, 0, 0, 0);
  my ($sum_luminance, $horizontal_edge_pixels, $vertical_edge_pixels, $horizontal_pairs, $vertical_pairs) = (0, 0, 0, 0, 0);

  for (my $y = $y0; $y < $y1; $y++) {
    for (my $x = $x0; $x < $x1; $x++) {
      my ($red, $green, $blue) = read_pixel_rgb($x, $y);
      my $luminance = pixel_luminance($red, $green, $blue);
      my $rgb_sum = $red + $green + $blue;
      $black_pixels++ if $rgb_sum <= 10;

      if (!is_sculpt_background_blue($red, $green, $blue)) {
        $non_background_pixels++;
        $sum_luminance += $luminance;
        if    ($luminance > 90) { $bright_pixels++; }
        elsif ($luminance > 55) { $mid_pixels++; }
        else                    { $dark_pixels++; }
      }

      # Edge density: count adjacent pixel pairs with noticeable luminance jump.
      if ($x + 1 < $x1) {
        my ($r2, $g2, $b2) = read_pixel_rgb($x + 1, $y);
        $horizontal_edge_pixels++ if abs(pixel_luminance($r2, $g2, $b2) - $luminance) > 12;
        $horizontal_pairs++;
      }
      if ($y + 1 < $y1) {
        my ($r2, $g2, $b2) = read_pixel_rgb($x, $y + 1);
        $vertical_edge_pixels++ if abs(pixel_luminance($r2, $g2, $b2) - $luminance) > 12;
        $vertical_pairs++;
      }
    }
  }

  my $non_background_or_one = $non_background_pixels || 1;

  # Row structure: how many rows contain content, and how often row occupancy changes.
  my $previous_row_occupancy = -1;
  my $row_occupancy_changes = 0;
  my $rows_with_content = 0;
  for (my $y = $y0; $y < $y1; $y++) {
    my $non_background_in_row = 0;
    my $row_pixel_count = 0;
    for (my $x = $x0; $x < $x1; $x++) {
      $row_pixel_count++;
      my ($red, $green, $blue) = read_pixel_rgb($x, $y);
      $non_background_in_row++ if !is_sculpt_background_blue($red, $green, $blue);
    }
    my $row_occupancy = $row_pixel_count ? $non_background_in_row / $row_pixel_count : 0;
    $rows_with_content++ if $row_occupancy > 0.05;
    $row_occupancy_changes++ if ($previous_row_occupancy >= 0 && abs($row_occupancy - $previous_row_occupancy) > 0.15);
    $previous_row_occupancy = $row_occupancy;
  }
  my $row_count = ($y1 - $y0) || 1;

  # Horizontal segments: count separated active columns (useful for button count / panels).
  my $inside_segment = 0;
  my $active_column_segments = 0;
  my $wide_active_column_segments = 0;
  my $current_segment_width = 0;
  for (my $x = $x0; $x < $x1; $x++) {
    my $non_background_in_column = 0;
    for (my $y = $y0; $y < $y1; $y++) {
      my ($red, $green, $blue) = read_pixel_rgb($x, $y);
      $non_background_in_column++ if !is_sculpt_background_blue($red, $green, $blue);
    }
    my $column_occupancy = $non_background_in_column / (($y1 - $y0) || 1);
    if ($column_occupancy > 0.2) {
      if (!$inside_segment) { $inside_segment = 1; $active_column_segments++; $current_segment_width = 0; }
      $current_segment_width++;
    } else {
      if ($inside_segment) { $wide_active_column_segments++ if $current_segment_width >= 10; }
      $inside_segment = 0;
    }
  }
  if ($inside_segment) { $wide_active_column_segments++ if $current_segment_width >= 10; }

  return {
    total_pixels          => $total_pixels,
    non_background_ratio  => $non_background_pixels / $total_pixels,
    black_ratio           => $black_pixels / $total_pixels,
    mean_luminance        => $sum_luminance / $non_background_or_one,
    bright_ratio          => $bright_pixels / $non_background_or_one,
    mid_ratio             => $mid_pixels / $non_background_or_one,
    dark_ratio            => $dark_pixels / $non_background_or_one,
    horizontal_edge_ratio => $horizontal_edge_pixels / ($horizontal_pairs || 1),
    vertical_edge_ratio   => $vertical_edge_pixels / ($vertical_pairs || 1),
    rows_with_content_ratio => $rows_with_content / $row_count,
    row_occupancy_changes => $row_occupancy_changes,
    active_column_segments => $active_column_segments,
    wide_active_column_segments => $wide_active_column_segments,
  };
}

sub value_in_range {
  my ($value, $minimum, $maximum) = @_;
  return $value >= $minimum && $value <= $maximum;
}

# Classify one region into exactly one known class (or return none/ambiguous at caller).
sub classify_region_metrics {
  my ($metrics) = @_;
  my @matching_classes;

  # Known error state: mostly black screen with a small gray text/banner at top-left.
  push @matching_classes, 'error-text-banner'
    if $metrics->{black_ratio} >= 0.85
    && value_in_range($metrics->{non_background_ratio}, 0.005, 0.15)
    && value_in_range($metrics->{mean_luminance}, 140, 200)
    && $metrics->{bright_ratio} >= 0.90
    && value_in_range($metrics->{horizontal_edge_ratio}, 0.005, 0.08)
    && value_in_range($metrics->{vertical_edge_ratio}, 0.005, 0.08)
    && value_in_range($metrics->{rows_with_content_ratio}, 0.05, 0.40)
    && value_in_range($metrics->{row_occupancy_changes}, 0, 6);

  # Known error state: plain black screen (no visible UI/text).
  push @matching_classes, 'black-screen'
    if $metrics->{black_ratio} >= 0.99
    && $metrics->{non_background_ratio} <= 0.005
    && $metrics->{horizontal_edge_ratio} <= 0.005
    && $metrics->{vertical_edge_ratio} <= 0.005
    && $metrics->{rows_with_content_ratio} <= 0.02;

  # Left dialog ("diagnostics" / depot area in reference layout): compact, bright-ish panel.
  push @matching_classes, 'dialog-diagnostics-depot'
    if value_in_range($metrics->{non_background_ratio}, 0.05, 0.30)
    && value_in_range($metrics->{mean_luminance}, 75, 120)
    && $metrics->{bright_ratio} >= 0.70
    && $metrics->{horizontal_edge_ratio} <= 0.08
    && $metrics->{vertical_edge_ratio} <= 0.06
    && value_in_range($metrics->{rows_with_content_ratio}, 0.05, 0.45)
    && value_in_range($metrics->{row_occupancy_changes}, 4, 25);

  # Component graph / Leitzentrale tree: many rows/nodes, visible structure.
  # Accept both "clean tree" (reference) and "tree with menu overlay on top" (configured website).
  my $looks_like_component_tree_clean =
       value_in_range($metrics->{non_background_ratio}, 0.15, 0.50)
    && value_in_range($metrics->{mean_luminance}, 115, 165)
    && $metrics->{mid_ratio} >= 0.12
    && value_in_range($metrics->{horizontal_edge_ratio}, 0.08, 0.22)
    && value_in_range($metrics->{vertical_edge_ratio}, 0.10, 0.26)
    && value_in_range($metrics->{rows_with_content_ratio}, 0.45, 0.90)
    && $metrics->{row_occupancy_changes} >= 15;
  my $looks_like_component_tree_with_overlay =
       value_in_range($metrics->{non_background_ratio}, 0.50, 0.95)
    && value_in_range($metrics->{mean_luminance}, 90, 170)
    && $metrics->{mid_ratio} >= 0.05
    && value_in_range($metrics->{horizontal_edge_ratio}, 0.10, 0.35)
    && value_in_range($metrics->{vertical_edge_ratio}, 0.10, 0.35)
    && value_in_range($metrics->{rows_with_content_ratio}, 0.70, 1.00)
    && $metrics->{row_occupancy_changes} >= 15;
  push @matching_classes, 'component-tree-leitzentrale'
    if $looks_like_component_tree_clean || $looks_like_component_tree_with_overlay;

  # Genode logo area: compact graphic/text with mid tones and some structure.
  # Accept reference logo and website logo (website can be more filled by background graphic).
  my $looks_like_logo_reference =
       value_in_range($metrics->{non_background_ratio}, 0.10, 0.45)
    && value_in_range($metrics->{mean_luminance}, 65, 110)
    && value_in_range($metrics->{mid_ratio}, 0.25, 0.70)
    && value_in_range($metrics->{bright_ratio}, 0.25, 0.70)
    && value_in_range($metrics->{horizontal_edge_ratio}, 0.06, 0.24)
    && value_in_range($metrics->{vertical_edge_ratio}, 0.06, 0.22)
    && value_in_range($metrics->{rows_with_content_ratio}, 0.45, 0.95)
    && value_in_range($metrics->{row_occupancy_changes}, 1, 12);
  my $looks_like_logo_configured =
       value_in_range($metrics->{non_background_ratio}, 0.45, 0.90)
    && value_in_range($metrics->{mean_luminance}, 45, 110)
    && value_in_range($metrics->{mid_ratio}, 0.20, 0.70)
    && value_in_range($metrics->{horizontal_edge_ratio}, 0.05, 0.20)
    && value_in_range($metrics->{vertical_edge_ratio}, 0.04, 0.18)
    && value_in_range($metrics->{rows_with_content_ratio}, 0.80, 1.00)
    && value_in_range($metrics->{row_occupancy_changes}, 1, 12)
    && $metrics->{wide_active_column_segments} >= 1;
  push @matching_classes, 'logo' if $looks_like_logo_reference || $looks_like_logo_configured;

  # Top-mid controls: 2 or 3 buttons (reference has 2; configured website has 3).
  # We require >=2 wide segments to avoid false positives from a single panel.
  push @matching_classes, 'top-mid-buttons'
    if value_in_range($metrics->{non_background_ratio}, 0.20, 0.70)
    && value_in_range($metrics->{mean_luminance}, 100, 170)
    && $metrics->{bright_ratio} >= 0.40
    && $metrics->{mid_ratio} <= 0.20
    && $metrics->{rows_with_content_ratio} >= 0.75
    && $metrics->{row_occupancy_changes} <= 12
    && $metrics->{wide_active_column_segments} >= 2;

  # Top-right system area (enlarged region: button + optional menu below).
  # Allowed class 1: inactive/closed system button (small button, rest background).
  # black_ratio guard avoids matching error banners on black screens.
  push @matching_classes, 'system-button-inactive'
    if $metrics->{black_ratio} <= 0.20
    && value_in_range($metrics->{non_background_ratio}, 0.005, 0.12)
    && value_in_range($metrics->{mean_luminance}, 100, 170)
    && $metrics->{bright_ratio} >= 0.40
    && value_in_range($metrics->{rows_with_content_ratio}, 0.02, 0.25)
    && value_in_range($metrics->{row_occupancy_changes}, 0, 8)
    && $metrics->{wide_active_column_segments} <= 1;

  # Allowed class 2: active system button (yellowish) + open system menu below.
  # High bright ratio + low mid ratio distinguishes flat menu panel from component-tree overlay.
  push @matching_classes, 'system-menu-open'
    if $metrics->{black_ratio} <= 0.20
    && value_in_range($metrics->{non_background_ratio}, 0.55, 0.98)
    && value_in_range($metrics->{mean_luminance}, 110, 190)
    && $metrics->{bright_ratio} >= 0.80
    && $metrics->{mid_ratio} <= 0.10
    && $metrics->{rows_with_content_ratio} >= 0.70
    && value_in_range($metrics->{row_occupancy_changes}, 8, 60)
    && $metrics->{wide_active_column_segments} >= 1;

  # Plain Sculpt blue background (no visible content).
  push @matching_classes, 'sculpt-blue-background'
    if $metrics->{black_ratio} <= 0.05
    && $metrics->{non_background_ratio} <= 0.01
    && $metrics->{rows_with_content_ratio} <= 0.02
    && $metrics->{row_occupancy_changes} <= 1
    && $metrics->{horizontal_edge_ratio} <= 0.01
    && $metrics->{vertical_edge_ratio} <= 0.01;

  # Generic desktop background / graphic backdrop (no strong UI structure, not plain blue).
  # Deliberately excludes small-bright-button signatures and dialog panels to avoid ambiguity.
  push @matching_classes, 'desktop-background'
    if $metrics->{black_ratio} <= 0.20
    && $metrics->{non_background_ratio} > 0.01
    && value_in_range($metrics->{mean_luminance}, 20, 140)
    && $metrics->{row_occupancy_changes} <= 8
    && $metrics->{horizontal_edge_ratio} <= 0.04
    && $metrics->{vertical_edge_ratio} <= 0.05
    && $metrics->{rows_with_content_ratio} <= 0.70
    && !($metrics->{bright_ratio} >= 0.70 && $metrics->{non_background_ratio} <= 0.20)
    && !($metrics->{bright_ratio} >= 0.40 && $metrics->{non_background_ratio} <= 0.12 && $metrics->{mean_luminance} >= 100);

  # Desktop graphic/background image (configured website): rich content but not a UI panel/tree.
  # Requires visible texture/detail (edges) to avoid matching logo/flat panels.
  push @matching_classes, 'desktop-graphic'
    if $metrics->{black_ratio} <= 0.10
    && $metrics->{non_background_ratio} >= 0.40
    && value_in_range($metrics->{mean_luminance}, 30, 140)
    && $metrics->{bright_ratio} <= 0.35
    && $metrics->{mid_ratio} >= 0.20
    && $metrics->{row_occupancy_changes} <= 12
    && $metrics->{rows_with_content_ratio} >= 0.70
    && ($metrics->{horizontal_edge_ratio} >= 0.15 || $metrics->{vertical_edge_ratio} >= 0.15);

  return @matching_classes;
}

print "IMAGE $image_path\n";
print "SIZE ${image_width}x${image_height} max=$max_value\n";
my $resolution_oracle = ($image_width == 1024 && $image_height == 768) ? 'MATCH_1024x768' : 'DIFFERS_from_1024x768';
print "RESOLUTION_ORACLE $resolution_oracle (quick/error-prone; not sufficient alone)\n";

# Reference GUI profile (Sculpt default-like layout, 1024x768 reference coordinates).
# Coordinates are ref-space rectangles [x0,y0,x1,y1] scaled to the actual image.
my @gui_regions_reference = (
  {name=>'top-mid-buttons',                 expected_classes=>['top-mid-buttons'],              reference_rect=>[350,4,700,30],    reference_size=>[1024,768]},
  # Enlarged to include button + optional open system menu below (yellow in mask).
  {name=>'top-right-system',                expected_classes=>['system-button-inactive','system-menu-open'], reference_rect=>[780,4,1019,312], reference_size=>[1024,768]},
  {name=>'component-tree-leitzentrale',     expected_classes=>['component-tree-leitzentrale'],  reference_rect=>[393,100,621,560], reference_size=>[1024,768]},
  # Diagnostics/depot dialog (not present on configured website screenshot).
  {name=>'dialog-diagnostics-depot-left',   expected_classes=>['dialog-diagnostics-depot'],     reference_rect=>[4,420,392,768],   reference_size=>[1024,768]},
  {name=>'logo',                            expected_classes=>['logo'],                         reference_rect=>[747,680,1015,740], reference_size=>[1024,768]},
);

# Configured-desktop profile (website screenshot): depot not visible, top-right menu open,
# component tree may be overlaid by menus, logo/background visible.
my @gui_regions_configured = (
  {name=>'top-mid-buttons',                 expected_classes=>['top-mid-buttons'],              reference_rect=>[350,4,700,30],    reference_size=>[1024,768]},
  {name=>'top-right-system',                expected_classes=>['system-menu-open','system-button-inactive'], reference_rect=>[780,4,1019,312], reference_size=>[1024,768]},
  {name=>'component-tree-leitzentrale',     expected_classes=>['component-tree-leitzentrale'],  reference_rect=>[393,100,621,560], reference_size=>[1024,768]},
  {name=>'logo',                            expected_classes=>['logo'],                         reference_rect=>[747,680,1015,740], reference_size=>[1024,768]},
  # Orange in mask: background/graphic sample (webbrowser/desktop graphic on website is ok).
  {name=>'background-graphic-sample',       expected_classes=>['desktop-background','desktop-graphic','sculpt-blue-background'], reference_rect=>[20,100,300,380], reference_size=>[1024,768]},
);

# Known error profile (3+3 image observed failure: black screen + gray top-left text banner).
my @error_regions = (
  {name=>'error-text-banner',               expected_classes=>['error-text-banner'], reference_rect=>[0,0,320,60],      reference_size=>[720,400]},
  {name=>'black-background-sample',         expected_classes=>['black-screen'],      reference_rect=>[320,100,700,350], reference_size=>[720,400]},
);

sub classify_single_class {
  my ($metrics) = @_;
  my @classes = classify_region_metrics($metrics);
  return $classes[0] if scalar(@classes) == 1;
  return 'AMBIGUOUS(' . join('|', @classes) . ')' if scalar(@classes) > 1;
  return 'unknown';
}

sub expected_classes_label {
  my ($region) = @_;
  return join(' OR ', @{$region->{expected_classes}});
}

sub class_is_expected {
  my ($class_name, $region) = @_;
  for my $expected (@{$region->{expected_classes}}) {
    return 1 if $class_name eq $expected;
  }
  return 0;
}

sub evaluate_region_map {
  my ($label, $regions) = @_;
  print "\n== REGION MAP: $label ==\n";
  my $all_regions_match = 1;
  my @rows;
  for my $region (@$regions) {
    my @rectangle = scale_rectangle_to_image(
      @{$region->{reference_rect}},
      @{$region->{reference_size}},
    );
    my $metrics = compute_region_metrics(@rectangle);
    my $classified_class = classify_single_class($metrics);
    my $is_match = class_is_expected($classified_class, $region) ? 1 : 0;
    $all_regions_match = 0 unless $is_match;

    printf "region=%s rect=(%d,%d)-(%d,%d) expect=%s got=%s ok=%s\n",
      $region->{name}, @rectangle, expected_classes_label($region), $classified_class, ($is_match ? 'YES' : 'NO');
    printf "  metrics nonbg=%.3f black=%.3f meanLum=%.1f bright=%.3f mid=%.3f dark=%.3f hEdge=%.4f vEdge=%.4f rowsWith=%.3f rowChanges=%d colSegs=%d wideColSegs=%d\n",
      $metrics->{non_background_ratio}, $metrics->{black_ratio}, $metrics->{mean_luminance},
      $metrics->{bright_ratio}, $metrics->{mid_ratio}, $metrics->{dark_ratio},
      $metrics->{horizontal_edge_ratio}, $metrics->{vertical_edge_ratio},
      $metrics->{rows_with_content_ratio}, $metrics->{row_occupancy_changes},
      $metrics->{active_column_segments}, $metrics->{wide_active_column_segments};

    push @rows, {
      region => $region->{name},
      expect => expected_classes_label($region),
      got    => $classified_class,
      ok     => ($is_match ? 'YES' : 'NO'),
    };
  }
  return ($all_regions_match, \@rows);
}

sub print_markdown_table {
  my ($title, $rows) = @_;
  print "\n### $title\n";
  print "| Region | Erwartet | Got | Korrekt |\n";
  print "|---|---|---|---|\n";
  for my $row (@$rows) {
    print "| $row->{region} | $row->{expect} | $row->{got} | $row->{ok} |\n";
  }
}

my @all_table_rows;
my $gui_reference_pass = 0;
my $gui_configured_pass = 0;
my $known_error_pass = 0;

if ($mode eq 'gui' || $mode eq 'auto') {
  if ($profile eq 'ref' || $profile eq 'all') {
    my ($pass, $rows) = evaluate_region_map('gui-reference (1024x768 ref)', \@gui_regions_reference);
    $gui_reference_pass = $pass;
    for my $row (@$rows) { push @all_table_rows, { %$row, region => "ref:$row->{region}" }; }
  }
  if ($profile eq 'configured' || $profile eq 'all') {
    my ($pass, $rows) = evaluate_region_map('gui-configured-desktop (website-calibrated)', \@gui_regions_configured);
    $gui_configured_pass = $pass;
    for my $row (@$rows) { push @all_table_rows, { %$row, region => "cfg:$row->{region}" }; }
  }
}
if ($mode eq 'error' || $mode eq 'auto') {
  my ($pass, $rows) = evaluate_region_map('known-error-black-screen (720x400 ref)', \@error_regions);
  $known_error_pass = $pass;
  for my $row (@$rows) { push @all_table_rows, { %$row, region => "err:$row->{region}" }; }
}

print_markdown_table('Region classification', \@all_table_rows);

sub count_matches {
  my ($prefix, $rows) = @_;
  my ($ok, $total) = (0, 0);
  for my $row (@$rows) {
    next unless $row->{region} =~ /^\Q$prefix\E/;
    $total++;
    $ok++ if $row->{ok} eq 'YES';
  }
  return ($ok, $total);
}
my ($ref_ok,$ref_n) = count_matches('ref:', \@all_table_rows);
my ($cfg_ok,$cfg_n) = count_matches('cfg:', \@all_table_rows);
my ($err_ok,$err_n) = count_matches('err:', \@all_table_rows);

print "\n== VERDICT ==\n";
print "GUI_REFERENCE_PASS=" . ($gui_reference_pass ? 'YES' : 'NO') . " ($ref_ok/$ref_n)\n";
print "GUI_CONFIGURED_PASS=" . ($gui_configured_pass ? 'YES' : 'NO') . " ($cfg_ok/$cfg_n)\n";
print "KNOWN_ERROR_BLACK_SCREEN_PASS=" . ($known_error_pass ? 'YES' : 'NO') . " ($err_ok/$err_n)\n";
if ($gui_reference_pass) { print "PRIMARY=SCULPT_GUI_REFERENCE_PASS\n"; }
elsif ($gui_configured_pass) { print "PRIMARY=SCULPT_GUI_CONFIGURED_PASS\n"; }
elsif ($known_error_pass) { print "PRIMARY=KNOWN_ERROR_BLACK_SCREEN_PASS\n"; }
else { print "PRIMARY=UNKNOWN_OR_MISMATCH\n"; }
