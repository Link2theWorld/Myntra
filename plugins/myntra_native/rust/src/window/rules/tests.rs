use super::*;

const TITLE: f64 = 28.0;

fn display(left: f64, top: f64, width: f64, height: f64, units: f64) -> Display {
    Display {
        area: Frame::new(left, top, width, height),
        work_area: Frame::new(left, top + 25.0, width, height - 25.0),
        units,
        scale: units,
        is_main: left == 0.0 && top == 0.0,
    }
}

fn saved(left: f64, top: f64, width: f64, height: f64) -> Placement {
    Placement {
        left: Some(left),
        top: Some(top),
        width,
        height,
        scale: None,
        maximized: false,
    }
}

fn put(placement: &Placement, displays: &[Display]) -> Frame {
    let wish = Wish::saved(placement, 1.0, false).unwrap();
    place(&wish, displays, None, TITLE).unwrap()
}

#[test]
fn the_first_window_is_in_the_middle_of_the_display_with_the_pointer() {
    let displays = [
        display(0.0, 0.0, 1600.0, 1000.0, 1.0),
        display(1600.0, 0.0, 1600.0, 1000.0, 1.0),
    ];
    let wish = Wish::first(DEFAULT_SIZE);
    let pointer = Some(Point {
        x: 2000.0,
        y: 300.0,
    });
    let there = place(&wish, &displays, pointer, TITLE).unwrap();
    assert_eq!(there, Frame::new(1950.0, 193.0, 900.0, 640.0));
    let here = place(&wish, &displays, None, TITLE).unwrap();
    assert_eq!(here.left, 350.0);
}

#[test]
fn the_first_window_leaves_some_of_a_small_display() {
    let displays = [display(0.0, 0.0, 800.0, 625.0, 1.0)];
    let frame = place(&Wish::first(DEFAULT_SIZE), &displays, None, TITLE).unwrap();
    assert_eq!(frame.size(), Size::new(720.0, 540.0));
}

#[test]
fn a_window_that_was_sized_by_hand_keeps_its_size() {
    let displays = [display(0.0, 0.0, 1470.0, 956.0, 1.0)];
    let placement = saved(100.0, 40.0, 500.0, 900.0);
    assert_eq!(
        put(&placement, &displays),
        Frame::new(100.0, 40.0, 500.0, 900.0)
    );
}

#[test]
fn a_size_below_the_smallest_grows_and_one_above_the_display_shrinks() {
    let displays = [display(0.0, 0.0, 1470.0, 956.0, 1.0)];
    assert_eq!(
        put(&saved(100.0, 40.0, 100.0, 100.0), &displays).size(),
        SMALLEST
    );
    assert_eq!(
        put(&saved(200.0, 125.0, 9000.0, 9000.0), &displays),
        Frame::new(0.0, 25.0, 1470.0, 931.0)
    );
}

#[test]
fn a_record_that_makes_no_sense_counts_as_none() {
    for broken in [0.0, -5.0, f64::NAN, f64::INFINITY] {
        let wide = saved(0.0, 0.0, broken, 600.0);
        let high = saved(0.0, 0.0, 600.0, broken);
        assert_eq!(Wish::saved(&wide, 1.0, false), None);
        assert_eq!(Wish::saved(&high, 1.0, false), None);
    }
    let placeless = Wish::saved(&saved(f64::NAN, 5.0, 600.0, 600.0), 1.0, false).unwrap();
    assert_eq!(placeless.place, None);
}

#[test]
fn a_window_on_a_display_that_is_gone_comes_to_the_one_with_the_pointer() {
    let displays = [display(0.0, 0.0, 1600.0, 1000.0, 1.0)];
    let wish = Wish::saved(&saved(2000.0, 100.0, 900.0, 640.0), 1.0, false).unwrap();
    let pointer = Some(Point { x: 5.0, y: 5.0 });
    let frame = place(&wish, &displays, pointer, TITLE).unwrap();
    assert_eq!(frame.left, 350.0);
}

#[test]
fn a_window_stays_where_its_title_bar_can_be_reached() {
    let displays = [display(0.0, 0.0, 1600.0, 1000.0, 1.0)];
    let stays = |left: f64, top: f64| {
        let frame = put(&saved(left, top, 900.0, 640.0), &displays);
        (frame.left, frame.top) == (left, top)
    };
    assert!(stays(-450.0, 100.0), "half of the bar is there");
    assert!(!stays(-451.0, 100.0), "less than half");
    assert!(stays(1150.0, 100.0));
    assert!(!stays(1151.0, 100.0));
    assert!(stays(100.0, 972.0), "only the bar is there");
    assert!(!stays(100.0, 973.0), "the bar is cut off below");
    assert!(!stays(100.0, 20.0), "the bar is under the menu bar");
}

#[test]
fn a_window_over_two_displays_stays() {
    let displays = [
        display(0.0, 0.0, 1600.0, 1000.0, 1.0),
        display(-1600.0, 0.0, 1600.0, 1000.0, 1.0),
    ];
    let frame = put(&saved(-450.0, 100.0, 900.0, 640.0), &displays);
    assert_eq!(frame, Frame::new(-450.0, 100.0, 900.0, 640.0));
}

#[test]
fn a_place_left_of_and_above_the_main_display_is_kept() {
    let displays = [
        display(0.0, 0.0, 1600.0, 1000.0, 1.0),
        display(-1280.0, -900.0, 1280.0, 900.0, 1.0),
    ];
    let frame = put(&saved(-1200.0, -700.0, 900.0, 640.0), &displays);
    assert_eq!((frame.left, frame.top), (-1200.0, -700.0));
}

/// Windows counts pixels of the screen, and a window is as big as before to the eye.
#[test]
fn a_window_looks_as_big_as_before_on_a_display_with_another_scale() {
    let displays = [
        display(0.0, 0.0, 1920.0, 1080.0, 1.0),
        display(1920.0, 0.0, 3840.0, 2160.0, 2.0),
    ];
    let placement = Placement {
        scale: Some(2.0),
        ..saved(1100.0, 100.0, 900.0, 640.0)
    };
    let wish = Wish::saved(&placement, 1.0, true).unwrap();
    let frame = place(&wish, &displays, None, TITLE).unwrap();
    assert_eq!(frame, Frame::new(2200.0, 200.0, 1800.0, 1280.0));
}

#[test]
fn an_old_record_without_a_scale_uses_that_of_the_window() {
    let old = saved(100.0, 80.0, 900.0, 640.0);
    let wish = Wish::saved(&old, 1.5, true).unwrap();
    assert_eq!(wish.place, Some(Point { x: 150.0, y: 120.0 }));
    let broken = Placement {
        scale: Some(0.0),
        ..old
    };
    assert_eq!(Wish::saved(&broken, 1.5, true), Some(wish));
}

/// What was saved comes back to the pixel at every scale Windows offers.
#[test]
fn a_record_comes_back_to_the_pixel() {
    for percent in [100, 125, 150, 175, 200, 225, 250, 300, 350] {
        let units = f64::from(percent) / 100.0;
        let displays = [display(0.0, 0.0, 7680.0, 4320.0, units)];
        for odd in 0..40 {
            let shift = f64::from(odd);
            let frame = Frame::new(101.0 + shift, 77.0 + shift, 1501.0 + shift, 1499.0 + shift);
            let area = frame.to_area(units);
            let placement = Placement {
                scale: Some(units),
                ..saved(area.left, area.top, area.width, area.height)
            };
            let wish = Wish::saved(&placement, 1.0, true).unwrap();
            assert_eq!(place(&wish, &displays, None, TITLE), Some(frame));
        }
    }
}

#[test]
fn no_display_is_no_place() {
    assert_eq!(place(&Wish::first(DEFAULT_SIZE), &[], None, TITLE), None);
}

#[test]
fn a_press_belongs_to_what_it_is_on() {
    let area = |left: f64, width: f64| Area {
        left,
        top: 0.0,
        width,
        height: 40.0,
    };
    let bar = TitleBar {
        height: 40.0,
        holes: vec![area(10.0, 50.0), area(520.0, 80.0)],
        maximize_button: Some(area(560.0, 40.0)),
    };
    let on = |x: f64, y: f64| spot(&bar, Point { x, y });
    assert_eq!(on(5.0, 5.0), Spot::Bar);
    assert_eq!(on(10.0, 5.0), Spot::Content);
    assert_eq!(on(60.0, 39.9), Spot::Bar);
    assert_eq!(on(60.0, 40.0), Spot::Content);
    assert_eq!(
        on(580.0, 5.0),
        Spot::Content,
        "something lies over the button"
    );
    let free = TitleBar {
        holes: Vec::new(),
        ..bar
    };
    assert_eq!(spot(&free, Point { x: 580.0, y: 5.0 }), Spot::Maximize);
}

#[test]
fn without_a_title_bar_everything_is_the_interface() {
    let none = TitleBar {
        height: 0.0,
        holes: Vec::new(),
        maximize_button: None,
    };
    assert_eq!(spot(&none, Point::default()), Spot::Content);
}

#[test]
fn the_screen_is_light_again_once_every_reason_is_over() {
    let dark = Darkness::default()
        .with(Dark::Locked, true)
        .with(Dark::Asleep, true)
        .with(Dark::Locked, true);
    assert!(dark.with(Dark::Locked, false).is_dark());
    assert!(
        !dark
            .with(Dark::Asleep, false)
            .with(Dark::Locked, false)
            .is_dark()
    );
}
