# Cadran Studio

Cadran Studio 0.5.11 est un éditeur macOS de cadrans pour la Redmi Watch 6. Composez un cadran par calques, prévisualisez les modes actif et veille, puis exportez le résultat au format `.face` ou envoyez-le par Bluetooth à une montre compatible.

![Éditeur de Cadran Studio avec le modèle Sprint et les réglages d’apparence](docs/screenshot.webp)

## Compiler sur Mac

Il faut macOS 14 ou ultérieur et les outils de développement d’Apple avec le SDK macOS. Depuis la racine du dépôt, lancez `./build.sh`. Le script compile et signe localement `Cadran Studio.app`, qu’il place dans le dossier parent du dépôt.

## Modèles et tests

Les modèles intégrés Sprint, Orbite, Dune et Polaire sont disponibles à la compilation. Si vous avez déjà ces fichiers `.cadran`, placez-les dans `Presets/` sous leurs noms d’origine avant de compiler. L’application affiche les modèles facultatifs qu’elle peut charger.

La suite complète `./Tests/run.sh` utilise ces deux modèles comme données de test. Elle exécute aussi un test simulé du transfert Bluetooth.

## Licence

Le texte de la GNU Affero General Public License version 3 figure dans [COPYING](COPYING). Les crédits des composants adaptés figurent dans [NOTICE](NOTICE).
