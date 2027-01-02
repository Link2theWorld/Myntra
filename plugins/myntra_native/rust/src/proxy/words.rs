//! The one question that is asked without the interface, in the languages it has.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Answer {
    OpenAgain,
    GoOnline,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Words {
    language: &'static str,
    pub text: &'static str,
    pub again: &'static str,
    pub online: &'static str,
}

static EVERY: [Words; 7] = [
    Words {
        language: "en",
        text: "Myntra has stopped twice in a row. Web pages stay blocked so that your real address does not show.",
        again: "Open Again",
        online: "Go Online Directly",
    },
    Words {
        language: "zh",
        text: "Myntra 连着停了两次。网页先拦着，免得露出真实地址。",
        again: "重新打开",
        online: "恢复直接上网",
    },
    Words {
        language: "ru",
        text: "Myntra завершилась два раза подряд. Сайты пока заблокированы, чтобы не раскрыть ваш настоящий адрес.",
        again: "Открыть снова",
        online: "Выйти в сеть напрямую",
    },
    Words {
        language: "ja",
        text: "Myntra が続けて2回停止しました。実際のアドレスが見えないよう、ウェブページは遮断したままです。",
        again: "もう一度開く",
        online: "直接接続に戻す",
    },
    Words {
        language: "ko",
        text: "Myntra가 연달아 두 번 중지되었습니다. 실제 주소가 드러나지 않도록 웹 페이지를 계속 차단합니다.",
        again: "다시 열기",
        online: "직접 연결로 되돌리기",
    },
    Words {
        language: "es",
        text: "Myntra se ha detenido dos veces seguidas. Las páginas web siguen bloqueadas para que no se vea tu dirección real.",
        again: "Abrir de nuevo",
        online: "Conectarse directamente",
    },
    Words {
        language: "fr",
        text: "Myntra s’est arrêté deux fois de suite. Les pages web restent bloquées pour que votre vraie adresse n’apparaisse pas.",
        again: "Rouvrir",
        online: "Se connecter directement",
    },
];

impl Words {
    /// For a tag such as `zh-Hans-US` or `ru_RU.UTF-8`.
    pub fn in_language(tag: &str) -> &'static Self {
        let language = tag.split(['-', '_', '.', '@']).next().unwrap_or_default();
        EVERY
            .iter()
            .find(|words| words.language.eq_ignore_ascii_case(language))
            .unwrap_or(&EVERY[0])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_question_comes_in_the_language_of_the_system_or_else_in_english() {
        assert_eq!(Words::in_language("zh-Hans-US").again, "重新打开");
        assert_eq!(Words::in_language("ru_RU.UTF-8").language, "ru");
        assert_eq!(Words::in_language("JA").language, "ja");
        for other in ["", "C", "de-DE", "zhx"] {
            assert_eq!(Words::in_language(other).language, "en", "{other}");
        }
    }
}
