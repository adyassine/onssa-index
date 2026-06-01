<?php

namespace App\Controller;

use App\Service\ProductIndex;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

class IndexController extends AbstractController
{
    #[Route('/', name: 'index')]
    public function index(Request $request, ProductIndex $index): Response
    {
        $filters = ['q' => $request->query->get('q', '')];
        foreach (array_keys(ProductIndex::TEXT_FILTERS) as $field) {
            $filters[$field] = $request->query->get($field, '');
        }
        foreach (array_keys(ProductIndex::CHOICE_FILTERS) as $field) {
            $filters[$field] = $request->query->get($field, '');
        }
        $filters['valid_only'] = $request->query->get('valid_only', '');

        $page = max(1, $request->query->getInt('page', 1));
        $result = $index->search($filters, $page);

        $choices = [];
        foreach (array_keys(ProductIndex::CHOICE_FILTERS) as $field) {
            $choices[$field] = $index->distinct($field);
        }
        $suggestions = [];
        foreach (array_keys(ProductIndex::TEXT_FILTERS) as $field) {
            $suggestions[$field] = $index->distinct($field);
        }

        return $this->render('index/index.html.twig', [
            'result' => $result,
            'filters' => $filters,
            'textFilters' => ProductIndex::TEXT_FILTERS,
            'choiceFilters' => ProductIndex::CHOICE_FILTERS,
            'choices' => $choices,
            'suggestions' => $suggestions,
            'totalAll' => $index->count(),
        ]);
    }
}
