use super::picture::Picture;

/// In the middle of a square, and only ever made smaller: the interface is better
/// at the rest.
pub fn fitted(width: u32, height: u32, rgba: &[u8], side: u32) -> Picture {
    let longest = width.max(height).max(1);
    let side = side.min(longest);
    let shrunk = |length: u32| (length * side).div_ceil(longest).clamp(1, side) as usize;
    let (narrow, low) = (shrunk(width), shrunk(height));
    let small = if side == longest {
        rgba.to_vec()
    } else {
        shrink(width as usize, rgba, narrow, low)
    };
    let side = side as usize;
    let (left, top) = ((side - narrow) / 2, (side - low) / 2);
    let mut square = vec![0; side * side * 4];
    for (row, line) in small.chunks_exact(narrow * 4).take(low).enumerate() {
        let start = ((top + row) * side + left) * 4;
        square[start..start + line.len()].copy_from_slice(line);
    }
    Picture {
        side: side as u32,
        rgba: square,
    }
}

/// Every new pixel is the mean of the old ones it covers, which weigh by their alpha.
fn shrink(width: usize, rgba: &[u8], narrow: usize, low: usize) -> Vec<u8> {
    let weighed: Vec<_> = rgba
        .as_chunks()
        .0
        .iter()
        .map(|&[red, green, blue, alpha]| {
            let weight = f32::from(alpha) / 255.0;
            [
                f32::from(red) * weight,
                f32::from(green) * weight,
                f32::from(blue) * weight,
                weight,
            ]
        })
        .collect();
    let height = weighed.len() / width;
    let turned = narrowed(&weighed, width, narrow);
    narrowed(&turned, height, low)
        .into_iter()
        .flat_map(|[red, green, blue, weight]| {
            let colour = |sum: f32| {
                if weight > 0.0 {
                    (sum / weight).round() as u8
                } else {
                    0
                }
            };
            [
                colour(red),
                colour(green),
                colour(blue),
                (weight * 255.0).round() as u8,
            ]
        })
        .collect()
}

/// Comes back turned on its side, so that twice gives a picture the right way up.
fn narrowed(pixels: &[[f32; 4]], width: usize, narrow: usize) -> Vec<[f32; 4]> {
    let height = pixels.len() / width;
    let step = width as f32 / narrow as f32;
    let mut turned = vec![[0.0; 4]; narrow * height];
    for (row, line) in pixels.chunks_exact(width).enumerate() {
        for column in 0..narrow {
            let (from, to) = (column as f32 * step, (column + 1) as f32 * step);
            let sums = &mut turned[column * height + row];
            let covered = from as usize..(to.ceil() as usize).min(width);
            for (at, pixel) in covered.clone().zip(&line[covered]) {
                let share = (to.min((at + 1) as f32) - from.max(at as f32)) / step;
                for (sum, value) in sums.iter_mut().zip(pixel) {
                    *sum += value * share;
                }
            }
        }
    }
    turned
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shrinking_keeps_the_colour_of_what_can_be_seen() {
        // Columns of red and of nothing, which is black underneath.
        let rgba = [255, 0, 0, 255, 0, 0, 0, 0].repeat(4 * 8);
        let small = fitted(8, 8, &rgba, 4);
        assert_eq!(small.side, 4);
        assert_eq!(small.rgba, [255, 0, 0, 128].repeat(16));
    }

    #[test]
    fn shrinking_by_a_part_of_a_pixel_loses_nothing() {
        let small = fitted(5, 5, &[9, 9, 9, 255].repeat(25), 3);
        assert_eq!(small.rgba, [9, 9, 9, 255].repeat(9));
    }

    #[test]
    fn a_wide_picture_sits_in_the_middle_of_a_square() {
        let wide = fitted(4, 2, &[1, 2, 3, 255].repeat(8), 64);
        assert_eq!(wide.side, 4);
        let alphas: Vec<_> = wide.rgba.iter().skip(3).step_by(4).copied().collect();
        assert_eq!(
            alphas,
            [
                0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 0
            ]
        );
    }
}
