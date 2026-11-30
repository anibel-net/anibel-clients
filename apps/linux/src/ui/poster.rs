use gtk::{glib, prelude::*, subclass::prelude::*};
use std::cell::Cell;

mod imp {
    use super::*;

    #[derive(glib::Properties)]
    #[properties(wrapper_type = super::Poster)]
    pub struct Poster {
        pub picture: gtk::Picture,
        #[property(get, set, minimum = 24, maximum = 512, default = 160)]
        pub natural_width: Cell<i32>,
    }

    impl Default for Poster {
        fn default() -> Self {
            Self {
                picture: gtk::Picture::new(),
                natural_width: Cell::new(160),
            }
        }
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Poster {
        const NAME: &'static str = "AnibelPoster";
        type Type = super::Poster;
        type ParentType = gtk::Widget;
    }

    #[glib::derived_properties]
    impl ObjectImpl for Poster {
        fn constructed(&self) {
            self.parent_constructed();
            self.picture.set_can_shrink(true);
            self.picture.set_content_fit(gtk::ContentFit::Cover);
            self.picture.set_parent(&*self.obj());
            self.obj()
                .connect_natural_width_notify(|poster| poster.queue_resize());
        }

        fn dispose(&self) {
            if self.picture.parent().is_some() {
                self.picture.unparent();
            }
        }
    }

    impl WidgetImpl for Poster {
        fn request_mode(&self) -> gtk::SizeRequestMode {
            gtk::SizeRequestMode::HeightForWidth
        }

        fn measure(&self, orientation: gtk::Orientation, for_size: i32) -> (i32, i32, i32, i32) {
            let width = self.natural_width.get();
            if orientation == gtk::Orientation::Horizontal {
                (width.min(104), width, -1, -1)
            } else if for_size < 0 {
                (width.min(104) * 3 / 2, width * 3 / 2, -1, -1)
            } else {
                let width = for_size.clamp(0, 16384);
                let height = width * 3 / 2;
                (height, height, -1, -1)
            }
        }

        fn size_allocate(&self, width: i32, height: i32, baseline: i32) {
            self.picture.allocate(width, height, baseline, None);
        }

        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            self.obj().snapshot_child(&self.picture, snapshot);
        }
    }
}

glib::wrapper! {
    pub struct Poster(ObjectSubclass<imp::Poster>) @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}

impl Poster {
    /// A stable 2:3 request keeps image dimensions and load timing out of layout.
    pub fn new(source: &str, width: i32) -> Self {
        let poster: Self = glib::Object::builder()
            .property("natural-width", width.clamp(24, 512))
            .build();
        poster.set_overflow(gtk::Overflow::Hidden);
        poster.add_css_class("card");
        crate::platform::images::load(&poster.imp().picture, source);
        poster
    }
}
